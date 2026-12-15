package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/ganeshrvel/go-mtpfs/mtp"
	"github.com/ganeshrvel/go-mtpx"
)

type FilePropInput struct {
	ObjectID uint32 `json:"objectId"`
	FullPath string `json:"fullPath"`
}

type Request struct {
	ID         string          `json:"id"`
	Cmd        string          `json:"cmd"`
	StorageID  uint32          `json:"storageId,omitempty"`
	Path       string          `json:"path,omitempty"`
	ObjectID   uint32          `json:"objectId,omitempty"`
	NewName    string          `json:"newName,omitempty"`
	Sources    []string        `json:"sources,omitempty"`
	Dest       string          `json:"dest,omitempty"`
	Props      []FilePropInput `json:"props,omitempty"`
	VirtualMTP bool            `json:"virtualMtp,omitempty"`
}

type StorageItem struct {
	ID               uint32 `json:"id"`
	Description      string `json:"description"`
	VolumeIdentifier string `json:"volumeIdentifier"`
	MaxCapacity      uint64 `json:"maxCapacity"`
	FreeSpaceInBytes uint64 `json:"freeSpaceInBytes"`
}

type DeviceSummary struct {
	Manufacturer string `json:"manufacturer"`
	Model        string `json:"model"`
	SerialNumber string `json:"serialNumber"`
	IsSwitchDBI  bool   `json:"isSwitchDBI"`
}

type FileEntry struct {
	ObjectID   uint32 `json:"objectId"`
	Name       string `json:"name"`
	FullPath   string `json:"fullPath"`
	ParentPath string `json:"parentPath"`
	IsDir      bool   `json:"isDir"`
	Size       int64  `json:"size"`
	ModTime    string `json:"modTime"`
}

type Response struct {
	ID         string         `json:"id,omitempty"`
	Type       string         `json:"type"`
	OK         bool           `json:"ok,omitempty"`
	Error      string         `json:"error,omitempty"`
	Device     *DeviceSummary `json:"device,omitempty"`
	Storages   []StorageItem  `json:"storages,omitempty"`
	Entries    []FileEntry    `json:"entries,omitempty"`
	FileName   string         `json:"fileName,omitempty"`
	SentBytes  int64          `json:"sentBytes,omitempty"`
	TotalBytes int64          `json:"totalBytes,omitempty"`
	Percent    float64        `json:"percent,omitempty"`
	SpeedMBps  float64        `json:"speedMBps,omitempty"`
	FilesSent  int64          `json:"filesSent,omitempty"`
	TotalFiles int64          `json:"totalFiles,omitempty"`
	Cancelled  bool           `json:"cancelled,omitempty"`
}

var (
	errCancelled = errors.New("transfer cancelled by user")

	outMu sync.Mutex

	devMu      sync.Mutex
	activeDev  *mtp.Device
	cancelFlag atomic.Bool
)

func emit(resp Response) {
	outMu.Lock()
	defer outMu.Unlock()
	b, err := json.Marshal(resp)
	if err != nil {
		return
	}
	fmt.Println(string(b))
}

func isMacJunkName(name string) bool {
	lower := strings.ToLower(name)
	if strings.HasPrefix(name, "._") {
		return true
	}
	switch lower {
	case ".ds_store", "__macosx", ".trashes", ".spotlight-v100", ".fseventsd", ".temporaryitems":
		return true
	default:
		return false
	}
}

func openSession() (*DeviceSummary, []StorageItem, error) {
	devMu.Lock()
	defer devMu.Unlock()

	if activeDev != nil {
		mtpx.Dispose(activeDev)
		activeDev = nil
	}

	dev, err := mtpx.Initialize(mtpx.Init{DebugMode: false})
	if err != nil {
		return nil, nil, err
	}
	dev.Timeout = 30000

	info, err := mtpx.FetchDeviceInfo(dev)
	if err != nil {
		mtpx.Dispose(dev)
		return nil, nil, err
	}

	storages, err := mtpx.FetchStorages(dev)
	if err != nil {
		mtpx.Dispose(dev)
		return nil, nil, err
	}

	activeDev = dev

	lowerAll := strings.ToLower(info.Manufacturer + " " + info.Model + " " + info.DeviceVersion)
	isDBI := strings.Contains(lowerAll, "switch") || strings.Contains(lowerAll, "dbi") || strings.Contains(lowerAll, "nintendo")
	var storageList []StorageItem
	for _, s := range storages {
		desc := strings.TrimSpace(s.Info.StorageDescription)
		volID := strings.TrimSpace(s.Info.VolumeLabel)
		lowerDesc := strings.ToLower(desc + " " + volID)
		if strings.Contains(lowerDesc, "microsd install") ||
			strings.Contains(lowerDesc, "nand install") ||
			strings.Contains(lowerDesc, "installed games") {
			isDBI = true
		}
		storageList = append(storageList, StorageItem{
			ID:               s.Sid,
			Description:      desc,
			VolumeIdentifier: volID,
			MaxCapacity:      s.Info.MaxCapability,
			FreeSpaceInBytes: s.Info.FreeSpaceInBytes,
		})
	}

	summary := &DeviceSummary{
		Manufacturer: strings.TrimSpace(info.Manufacturer),
		Model:        strings.TrimSpace(info.Model),
		SerialNumber: strings.TrimSpace(info.SerialNumber),
		IsSwitchDBI:  isDBI,
	}
	return summary, storageList, nil
}

func closeSession() {
	devMu.Lock()
	defer devMu.Unlock()
	if activeDev != nil {
		mtpx.Dispose(activeDev)
		activeDev = nil
	}
}

func getDevice() (*mtp.Device, error) {
	devMu.Lock()
	defer devMu.Unlock()
	if activeDev == nil {
		return nil, errors.New("MTP 设备未连接")
	}
	return activeDev, nil
}

func listDirectory(storageID uint32, dirPath string) ([]FileEntry, error) {
	dev, err := getDevice()
	if err != nil {
		return nil, err
	}
	if dirPath == "" {
		dirPath = "/"
	}
	dev.Timeout = 15000

	entries := make([]FileEntry, 0)
	_, _, _, err = mtpx.Walk(
		dev,
		storageID,
		dirPath,
		false,
		true,
		false,
		func(objectId uint32, fi *mtpx.FileInfo, walkErr error) error {
			if walkErr != nil {
				return walkErr
			}
			if fi == nil || fi.Name == "" {
				return nil
			}
			if fi.FullPath == dirPath && fi.IsDir && dirPath == "/" {
				return nil
			}
			entries = append(entries, FileEntry{
				ObjectID:   objectId,
				Name:       fi.Name,
				FullPath:   fi.FullPath,
				ParentPath: fi.ParentPath,
				IsDir:      fi.IsDir,
				Size:       fi.Size,
				ModTime:    fi.ModTime.Format(time.RFC3339),
			})
			return nil
		},
	)
	if err != nil {
		return nil, err
	}
	return entries, nil
}

type uploadUnit struct {
	localPath string
	destDir   string
	size      int64
	modTime   time.Time
}

func collectCleanUploadUnits(sources []string, destRoot string) ([]uploadUnit, int64, error) {
	if destRoot == "" {
		destRoot = "/"
	}
	units := make([]uploadUnit, 0)
	var totalBytes int64

	for _, src := range sources {
		info, err := os.Lstat(src)
		if err != nil {
			return nil, 0, err
		}
		if info.Mode()&os.ModeSymlink != 0 {
			continue
		}
		baseName := filepath.Base(src)
		if isMacJunkName(baseName) {
			continue
		}

		if !info.IsDir() {
			units = append(units, uploadUnit{
				localPath: src,
				destDir:   destRoot,
				size:      info.Size(),
				modTime:   info.ModTime(),
			})
			totalBytes += info.Size()
			continue
		}

		parentOfSrc := filepath.Dir(src)
		err = filepath.WalkDir(src, func(p string, d fs.DirEntry, walkErr error) error {
			if walkErr != nil {
				return walkErr
			}
			name := d.Name()
			if d.Type()&os.ModeSymlink != 0 {
				if d.IsDir() {
					return fs.SkipDir
				}
				return nil
			}
			if isMacJunkName(name) {
				if d.IsDir() {
					return fs.SkipDir
				}
				return nil
			}
			if d.IsDir() {
				return nil
			}
			fi, err := d.Info()
			if err != nil {
				return err
			}
			relDir, err := filepath.Rel(parentOfSrc, filepath.Dir(p))
			if err != nil {
				return err
			}
			targetDir := destRoot
			if relDir != "." && relDir != "" {
				slashRel := filepath.ToSlash(relDir)
				if destRoot == "/" {
					targetDir = "/" + slashRel
				} else {
					targetDir = strings.TrimRight(destRoot, "/") + "/" + slashRel
				}
			}
			units = append(units, uploadUnit{
				localPath: p,
				destDir:   targetDir,
				size:      fi.Size(),
				modTime:   fi.ModTime(),
			})
			totalBytes += fi.Size()
			return nil
		})
		if err != nil {
			return nil, 0, err
		}
	}
	return units, totalBytes, nil
}

func resolveDestDirCached(
	dev *mtp.Device,
	storageID uint32,
	destDir string,
	dirCache map[string]uint32,
) (uint32, error) {
	cleanDir := strings.TrimRight(destDir, "/")
	if cleanDir == "" {
		cleanDir = "/"
	}
	if id, ok := dirCache[cleanDir]; ok {
		return id, nil
	}
	if cleanDir == "/" {
		dirCache["/"] = mtpx.ParentObjectId
		return mtpx.ParentObjectId, nil
	}
	id, err := mtpx.MakeDirectory(dev, storageID, cleanDir)
	if err != nil {
		return 0, err
	}
	dirCache[cleanDir] = id
	return id, nil
}

func fetchExistingFilesInDirCached(
	dev *mtp.Device,
	storageID uint32,
	destDir string,
	existingCache map[string]map[string]uint32,
) map[string]uint32 {
	cleanDir := strings.TrimRight(destDir, "/")
	if cleanDir == "" {
		cleanDir = "/"
	}
	if existing, ok := existingCache[cleanDir]; ok {
		return existing
	}

	m := make(map[string]uint32)
	_, _, _, err := mtpx.Walk(
		dev,
		storageID,
		cleanDir,
		false,
		true,
		false,
		func(objectId uint32, fi *mtpx.FileInfo, walkErr error) error {
			if walkErr != nil || fi == nil || fi.Name == "" || fi.IsDir {
				return nil
			}
			m[fi.Name] = objectId
			return nil
		},
	)
	if err == nil {
		existingCache[cleanDir] = m
	}
	return m
}

func sendSingleFileFast(
	dev *mtp.Device,
	storageID uint32,
	parentID uint32,
	unit uploadUnit,
	existingFiles map[string]uint32,
	skipOverwriteCheck bool,
	onSent func(sent int64) error,
) (uint32, error) {
	fileName := filepath.Base(unit.localPath)

	if !skipOverwriteCheck && existingFiles != nil {
		if existingObjID, exists := existingFiles[fileName]; exists {
			if err := mtpx.DeleteFile(dev, storageID, []mtpx.FileProp{{ObjectId: existingObjID}}); err != nil {
				return 0, err
			}
			delete(existingFiles, fileName)
		}
	}

	f, err := os.Open(unit.localPath)
	if err != nil {
		return 0, err
	}
	defer f.Close()

	var compressedSize uint32
	if unit.size > 0xFFFFFFFF {
		compressedSize = 0xFFFFFFFF
	} else {
		compressedSize = uint32(unit.size)
	}

	objInfo := mtp.ObjectInfo{
		StorageID:        storageID,
		ObjectFormat:     mtp.OFC_Undefined,
		ParentObject:     parentID,
		Filename:         fileName,
		CompressedSize:   compressedSize,
		ModificationDate: unit.modTime,
	}

	_, _, objID, err := dev.SendObjectInfo(storageID, parentID, &objInfo)
	if err != nil {
		return objID, err
	}

	err = dev.SendObject(f, unit.size, func(sent int64) error {
		return onSent(sent)
	})
	if err != nil {
		return objID, err
	}

	if existingFiles != nil {
		existingFiles[fileName] = objID
	}
	return objID, nil
}

func runUpload(req Request) {
	dev, err := getDevice()
	if err != nil {
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
		return
	}

	units, totalBytes, err := collectCleanUploadUnits(req.Sources, req.Dest)
	if err != nil {
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
		return
	}
	if len(units) == 0 {
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: "没有可上传的有效文件（已过滤 Mac 隐藏文件）"})
		return
	}

	cancelFlag.Store(false)
	dev.Timeout = 60000

	dirCache := map[string]uint32{"/": mtpx.ParentObjectId}
	existingCache := make(map[string]map[string]uint32)

	var completedBytes int64
	var filesSent int64
	totalFiles := int64(len(units))
	lastEmit := time.Time{}
	lastSpeedSampleTime := time.Now()
	var lastSpeedSampleBytes int64
	var currentSpeedMBps float64

	for _, unit := range units {
		if cancelFlag.Load() {
			closeSession()
			emit(Response{ID: req.ID, Type: "result", OK: false, Cancelled: true, Error: "已取消传输并重置 USB 会话"})
			return
		}

		parentID, err := resolveDestDirCached(dev, req.StorageID, unit.destDir, dirCache)
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}

		var existingFiles map[string]uint32
		if !req.VirtualMTP {
			existingFiles = fetchExistingFilesInDirCached(dev, req.StorageID, unit.destDir, existingCache)
		}

		fileName := filepath.Base(unit.localPath)
		_, upErr := sendSingleFileFast(
			dev,
			req.StorageID,
			parentID,
			unit,
			existingFiles,
			req.VirtualMTP,
			func(sent int64) error {
				if cancelFlag.Load() {
					return errCancelled
				}
				overallSent := completedBytes + sent
				now := time.Now()
				if dt := now.Sub(lastSpeedSampleTime).Seconds(); dt >= 0.4 {
					delta := overallSent - lastSpeedSampleBytes
					if delta >= 0 {
						currentSpeedMBps = (float64(delta) / (1024.0 * 1024.0)) / dt
					}
					lastSpeedSampleTime = now
					lastSpeedSampleBytes = overallSent
				}

				if now.Sub(lastEmit) >= 120*time.Millisecond || sent == unit.size {
					lastEmit = now
					pct := 0.0
					if totalBytes > 0 {
						pct = (float64(overallSent) / float64(totalBytes)) * 100.0
						if pct > 100.0 {
							pct = 100.0
						}
					}
					emit(Response{
						ID:         req.ID,
						Type:       "progress",
						FileName:   fileName,
						SentBytes:  overallSent,
						TotalBytes: totalBytes,
						Percent:    pct,
						SpeedMBps:  currentSpeedMBps,
						FilesSent:  filesSent,
						TotalFiles: totalFiles,
					})
				}
				return nil
			},
		)

		if upErr != nil {
			if cancelFlag.Load() || errors.Is(upErr, errCancelled) {
				closeSession()
				emit(Response{ID: req.ID, Type: "result", OK: false, Cancelled: true, Error: "已取消传输并重置 MTP 会话"})
				return
			}
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: upErr.Error()})
			return
		}

		completedBytes += unit.size
		filesSent++
	}

	emit(Response{
		ID:         req.ID,
		Type:       "result",
		OK:         true,
		SentBytes:  completedBytes,
		TotalBytes: totalBytes,
		Percent:    100.0,
		FilesSent:  filesSent,
		TotalFiles: totalFiles,
	})
}

func runDownload(req Request) {
	dev, err := getDevice()
	if err != nil {
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
		return
	}
	if len(req.Sources) == 0 || req.Dest == "" {
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: "缺少下载源文件或目标目录"})
		return
	}

	cancelFlag.Store(false)
	dev.Timeout = 60000
	lastEmit := time.Time{}

	filesSent, sizeSent, dlErr := mtpx.DownloadFiles(
		dev,
		req.StorageID,
		req.Sources,
		req.Dest,
		true,
		func(fi *mtpx.FileInfo, cbErr error) error {
			if cancelFlag.Load() {
				return errCancelled
			}
			return cbErr
		},
		func(pi *mtpx.ProgressInfo, cbErr error) error {
			if cancelFlag.Load() {
				return errCancelled
			}
			if cbErr != nil {
				return cbErr
			}
			if pi == nil {
				return nil
			}
			if time.Since(lastEmit) >= 120*time.Millisecond || pi.Status == mtpx.Completed {
				lastEmit = time.Now()
				var sent, total int64
				var pct float64
				if pi.BulkFileSize != nil && pi.BulkFileSize.Total > 0 {
					sent = pi.BulkFileSize.Sent
					total = pi.BulkFileSize.Total
					pct = float64(pi.BulkFileSize.Progress)
				} else if pi.ActiveFileSize != nil {
					sent = pi.ActiveFileSize.Sent
					total = pi.ActiveFileSize.Total
					pct = float64(pi.ActiveFileSize.Progress)
				}
				name := ""
				if pi.FileInfo != nil {
					name = pi.FileInfo.Name
				}
				emit(Response{
					ID:         req.ID,
					Type:       "progress",
					FileName:   name,
					SentBytes:  sent,
					TotalBytes: total,
					Percent:    pct,
					SpeedMBps:  pi.Speed,
					FilesSent:  pi.FilesSent,
					TotalFiles: pi.TotalFiles,
				})
			}
			return nil
		},
	)

	if dlErr != nil {
		if cancelFlag.Load() || errors.Is(dlErr, errCancelled) {
			closeSession()
			emit(Response{ID: req.ID, Type: "result", OK: false, Cancelled: true, Error: "已取消下载并重置 MTP 会话"})
			return
		}
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: dlErr.Error()})
		return
	}

	emit(Response{
		ID:         req.ID,
		Type:       "result",
		OK:         true,
		SentBytes:  sizeSent,
		TotalBytes: sizeSent,
		Percent:    100.0,
		FilesSent:  filesSent,
		TotalFiles: filesSent,
	})
}

func handleCommand(req Request) {
	switch req.Cmd {
	case "connect":
		devSummary, storages, err := openSession()
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		emit(Response{
			ID:       req.ID,
			Type:     "result",
			OK:       true,
			Device:   devSummary,
			Storages: storages,
		})

	case "disconnect":
		closeSession()
		emit(Response{ID: req.ID, Type: "result", OK: true})

	case "storages":
		dev, err := getDevice()
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		storages, err := mtpx.FetchStorages(dev)
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		out := make([]StorageItem, 0, len(storages))
		for _, s := range storages {
			out = append(out, StorageItem{
				ID:               s.Sid,
				Description:      strings.TrimSpace(s.Info.StorageDescription),
				VolumeIdentifier: strings.TrimSpace(s.Info.VolumeLabel),
				MaxCapacity:      s.Info.MaxCapability,
				FreeSpaceInBytes: s.Info.FreeSpaceInBytes,
			})
		}
		emit(Response{ID: req.ID, Type: "result", OK: true, Storages: out})

	case "ls":
		entries, err := listDirectory(req.StorageID, req.Path)
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		emit(Response{ID: req.ID, Type: "result", OK: true, Entries: entries})

	case "mkdir":
		dev, err := getDevice()
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		if _, err := mtpx.MakeDirectory(dev, req.StorageID, req.Path); err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		emit(Response{ID: req.ID, Type: "result", OK: true})

	case "rm":
		dev, err := getDevice()
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		prop := mtpx.FileProp{ObjectId: req.ObjectID, FullPath: req.Path}
		if err := mtpx.DeleteFile(dev, req.StorageID, []mtpx.FileProp{prop}); err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		emit(Response{ID: req.ID, Type: "result", OK: true})

	case "rmBatch":
		dev, err := getDevice()
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		dev.Timeout = 30000
		cancelFlag.Store(false)
		total := int64(len(req.Props))
		props := make([]mtpx.FileProp, 0, len(req.Props))
		for _, p := range req.Props {
			props = append(props, mtpx.FileProp{ObjectId: p.ObjectID, FullPath: p.FullPath})
		}
		for idx, prop := range props {
			if cancelFlag.Load() {
				closeSession()
				emit(Response{ID: req.ID, Type: "result", OK: false, Cancelled: true, Error: "已取消批量删除并重置 USB 会话"})
				return
			}
			if err := mtpx.DeleteFile(dev, req.StorageID, []mtpx.FileProp{prop}); err != nil {
				emit(Response{ID: req.ID, Type: "result", OK: false, Error: fmt.Sprintf("删除 %s 失败: %v", prop.FullPath, err)})
				return
			}
			emit(Response{
				ID:         req.ID,
				Type:       "progress",
				FileName:   filepath.Base(prop.FullPath),
				SentBytes:  int64(idx + 1),
				TotalBytes: total,
				Percent:    (float64(idx+1) / float64(max(1, total))) * 100.0,
				FilesSent:  int64(idx + 1),
				TotalFiles: total,
			})
		}
		emit(Response{ID: req.ID, Type: "result", OK: true, FilesSent: total, TotalFiles: total})

	case "rename":
		dev, err := getDevice()
		if err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		prop := mtpx.FileProp{ObjectId: req.ObjectID, FullPath: req.Path}
		if _, err := mtpx.RenameFile(dev, req.StorageID, prop, req.NewName); err != nil {
			emit(Response{ID: req.ID, Type: "result", OK: false, Error: err.Error()})
			return
		}
		emit(Response{ID: req.ID, Type: "result", OK: true})

	case "upload":
		runUpload(req)

	case "download":
		runDownload(req)

	default:
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: "未知命令: " + req.Cmd})
	}
}

func main() {
	defer closeSession()

	scanner := bufio.NewScanner(os.Stdin)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)

	workCh := make(chan Request, 64)
	go func() {
		for req := range workCh {
			handleCommand(req)
		}
	}()

	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		var req Request
		if err := json.Unmarshal([]byte(line), &req); err != nil {
			emit(Response{Type: "result", OK: false, Error: "JSON 解析失败: " + err.Error()})
			continue
		}
		if req.Cmd == "cancel" {
			cancelFlag.Store(true)
			emit(Response{ID: req.ID, Type: "ack", OK: true})
			continue
		}
		if req.Cmd == "quit" {
			closeSession()
			emit(Response{ID: req.ID, Type: "result", OK: true})
			return
		}
		workCh <- req
	}
}
