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

type Request struct {
	ID        string   `json:"id"`
	Cmd       string   `json:"cmd"`
	StorageID uint32   `json:"storageId,omitempty"`
	Path      string   `json:"path,omitempty"`
	ObjectID  uint32   `json:"objectId,omitempty"`
	NewName   string   `json:"newName,omitempty"`
	Sources   []string `json:"sources,omitempty"`
	Dest      string   `json:"dest,omitempty"`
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

	devMu        sync.Mutex
	activeDev    *mtp.Device
	cancelFlag   atomic.Bool
	transferBusy atomic.Bool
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
	// Longer timeout for Switch DBI large file streaming & decompression pauses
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

	entries := make([]FileEntry, 0)
	_, _, _, err = mtpx.Walk(
		dev,
		storageID,
		dirPath,
		false, // non-recursive: never trigger deep pre-read probes on Switch DBI
		true,
		false,
		func(objectId uint32, fi *mtpx.FileInfo, walkErr error) error {
			if walkErr != nil {
				return walkErr
			}
			if fi == nil || fi.Name == "" {
				return nil
			}
			// Skip root marker entry itself if returned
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
		emit(Response{ID: req.ID, Type: "result", OK: false, Error: "没有可上传的有效文件（可能全为 Mac 隐藏垃圾文件）"})
		return
	}

	cancelFlag.Store(false)
	transferBusy.Store(true)
	defer transferBusy.Store(false)

	dev.Timeout = 60000
	var completedBytes int64
	var filesSent int64
	totalFiles := int64(len(units))
	lastEmit := time.Time{}

	for _, unit := range units {
		if cancelFlag.Load() {
			closeSession()
			emit(Response{ID: req.ID, Type: "result", OK: false, Cancelled: true, Error: "已取消传输并重置 USB 会话"})
			return
		}

		fileName := filepath.Base(unit.localPath)
		var currentFileSent int64

		_, _, _, upErr := mtpx.UploadFiles(
			dev,
			req.StorageID,
			[]string{unit.localPath},
			unit.destDir,
			false, // skip redundant local preprocess since we already computed clean sizes
			nil,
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
				if pi.ActiveFileSize != nil {
					currentFileSent = pi.ActiveFileSize.Sent
				}
				overallSent := completedBytes + currentFileSent
				pct := float64(0)
				if totalBytes > 0 {
					pct = (float64(overallSent) / float64(totalBytes)) * 100.0
					if pct > 100.0 {
						pct = 100.0
					}
				}
				if time.Since(lastEmit) >= 120*time.Millisecond || pi.Status == mtpx.Completed {
					lastEmit = time.Now()
					emit(Response{
						ID:         req.ID,
						Type:       "progress",
						FileName:   fileName,
						SentBytes:  overallSent,
						TotalBytes: totalBytes,
						Percent:    pct,
						SpeedMBps:  pi.Speed,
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
	transferBusy.Store(true)
	defer transferBusy.Store(false)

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

	workCh := make(chan Request, 16)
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
