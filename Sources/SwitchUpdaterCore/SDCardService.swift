import AppKit
import Foundation

public struct SDCardService: Sendable {
    public static let coreProtectedFolderNames: Set<String> = [
        "emummc",
        "nintendo"
    ]

    public static let knownOptionalPreserveNotes: [String: String] = [
        "jksv": "JKSV 导出的游戏存档备份（非工具本体，建议保留防丢）",
        "checkpoint": "Checkpoint 导出的游戏存档备份（建议保留）",
        "themes": "自制主题素材库（非必须，按需选择是否保留）",
        "tinfoil": "Tinfoil 配置与数据",
        "backup": "NAND / 系统备份文件",
        "roms": "模拟器 ROM 文件",
        "retroarch": "RetroArch 模拟器数据",
        "warmboot_mariko": "Mariko 休眠唤醒缓存（极小且有用，建议保留）",
        "emuiibo": "Amiibo 模拟数据"
    ]

    public static let defaultOptionalPreserveNames: Set<String> = [
        "jksv",
        "checkpoint",
        "backup",
        "roms",
        "retroarch",
        "warmboot_mariko",
        "emuiibo"
    ]

    public static let macSystemJunkTopLevelNames: Set<String> = [
        ".ds_store",
        ".trashes",
        ".spotlight-v100",
        ".fseventsd",
        ".temporaryitems",
        "__macosx"
    ]

    public init() {}

    public func scanMountedVolumes() async -> [SDVolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
            .volumeIsRootFileSystemKey,
            .volumeLocalizedFormatDescriptionKey
        ]

        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        var results: [SDVolumeInfo] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.volumeIsRootFileSystem == true { continue }
            if url.path == "/" || url.path.hasPrefix("/System/Volumes") { continue }

            let name = values.volumeName ?? url.lastPathComponent
            let isRemovable = (values.volumeIsRemovable ?? false) || (values.volumeIsEjectable ?? false)
            let isInternal = values.volumeIsInternal ?? false
            let isExternal = !isInternal || isRemovable

            // Only show external/removable drives or FAT/exFAT volumes by default
            let diskInfo = await fetchDiskUtilInfo(for: url)
            let fsName = diskInfo.filesystem ?? values.volumeLocalizedFormatDescription ?? "Unknown"
            let lowerFS = fsName.lowercased()
            let isFatLike = lowerFS.contains("fat") || lowerFS.contains("ms-dos") || lowerFS.contains("exfat")

            guard isExternal || isFatLike else { continue }

            let totalBytes = Int64(values.volumeTotalCapacity ?? 0)
            let availBytes = Int64(values.volumeAvailableCapacity ?? 0)
            let info = buildVolumeInfo(
                url: url,
                name: name,
                filesystem: fsName,
                totalCapacityBytes: totalBytes,
                availableCapacityBytes: availBytes,
                isRemovable: isRemovable,
                isExternal: isExternal,
                isCustomFolder: false
            )
            results.append(info)
        }

        return results.sorted { lhs, rhs in
            if lhs.isLikelySwitchSD != rhs.isLikelySwitchSD {
                return lhs.isLikelySwitchSD && !rhs.isLikelySwitchSD
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public func inspectCustomFolder(at url: URL) async -> SDVolumeInfo {
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeIsRemovableKey,
            .volumeIsInternalKey,
            .volumeLocalizedFormatDescriptionKey
        ])
        let diskInfo = await fetchDiskUtilInfo(for: url)
        let fsName = diskInfo.filesystem ?? values?.volumeLocalizedFormatDescription ?? "Local Folder"
        let isRemovable = values?.volumeIsRemovable ?? false
        let isExternal = !(values?.volumeIsInternal ?? true) || isRemovable

        return buildVolumeInfo(
            url: url,
            name: url.lastPathComponent,
            filesystem: fsName,
            totalCapacityBytes: Int64(values?.volumeTotalCapacity ?? 0),
            availableCapacityBytes: Int64(values?.volumeAvailableCapacity ?? 0),
            isRemovable: isRemovable,
            isExternal: isExternal,
            isCustomFolder: true
        )
    }

    public func scanPreserveItems(at volumeURL: URL) throws -> [PreserveItem] {
        let fm = FileManager.default
        let contents = try fm.contentsOfDirectory(
            at: volumeURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )

        var items: [PreserveItem] = []
        for itemURL in contents {
            let name = itemURL.lastPathComponent
            let lower = name.lowercased()

            if Self.macSystemJunkTopLevelNames.contains(lower) || name.hasPrefix("._") {
                continue
            }

            let isDir = (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let isCore = Self.coreProtectedFolderNames.contains(lower)
            let note: String?
            if lower == "emummc" {
                note = "虚拟系统核心目录（强制保留）"
            } else if lower == "nintendo" {
                note = "游戏本体与存档目录（强制保留）"
            } else {
                note = Self.knownOptionalPreserveNotes[lower]
            }

            let defaultSelected = isCore || Self.defaultOptionalPreserveNames.contains(lower)
            items.append(
                PreserveItem(
                    name: name,
                    isDirectory: isDir,
                    isCoreProtected: isCore,
                    isSelected: defaultSelected,
                    note: note
                )
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.isCoreProtected != rhs.isCoreProtected {
                return lhs.isCoreProtected && !rhs.isCoreProtected
            }
            if lhs.isSelected != rhs.isSelected {
                return lhs.isSelected && !rhs.isSelected
            }
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public func validateSafeTarget(_ url: URL) throws {
        let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
        let path = standardized.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

        let forbiddenExactPaths: Set<String> = [
            "/",
            "/System",
            "/Applications",
            "/Library",
            "/Users",
            "/Volumes",
            "/bin",
            "/sbin",
            "/usr",
            "/var",
            "/etc",
            "/private",
            "/tmp",
            "/private/tmp",
            homePath,
            "\(homePath)/Desktop",
            "\(homePath)/Documents",
            "\(homePath)/Downloads"
        ]

        if forbiddenExactPaths.contains(path) {
            throw SwitchUpdaterError.unsafeTargetPath(path)
        }

        let forbiddenPrefixes = ["/System/", "/Library/", "/usr/", "/bin/", "/sbin/"]
        if forbiddenPrefixes.contains(where: { path.hasPrefix($0) }) {
            throw SwitchUpdaterError.unsafeTargetPath(path)
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            throw SwitchUpdaterError.unsafeTargetPath("目标目录不存在：\(path)")
        }
    }

    public func ejectVolume(at url: URL) async throws {
        _ = try? await ProcessRunner.run(executable: "/bin/sync", arguments: [])
        do {
            try await MainActor.run {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            }
        } catch {
            let result = try await ProcessRunner.run(executable: "/usr/sbin/diskutil", arguments: ["eject", url.path])
            if result.exitCode != 0 {
                throw SwitchUpdaterError.commandFailed(
                    command: "diskutil eject \(url.path)",
                    exitCode: result.exitCode,
                    stderr: result.stderr.isEmpty ? error.localizedDescription : result.stderr
                )
            }
        }
    }

    private func buildVolumeInfo(
        url: URL,
        name: String,
        filesystem: String,
        totalCapacityBytes: Int64,
        availableCapacityBytes: Int64,
        isRemovable: Bool,
        isExternal: Bool,
        isCustomFolder: Bool
    ) -> SDVolumeInfo {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        let lowerSet = Set(entries.map { $0.lowercased() })

        return SDVolumeInfo(
            id: url.standardizedFileURL.path,
            name: name,
            url: url,
            filesystem: filesystem,
            totalCapacityBytes: totalCapacityBytes,
            availableCapacityBytes: availableCapacityBytes,
            isRemovable: isRemovable,
            isExternal: isExternal,
            isCustomFolder: isCustomFolder,
            hasEmuMMC: lowerSet.contains("emummc"),
            hasNintendo: lowerSet.contains("nintendo"),
            hasAtmosphere: lowerSet.contains("atmosphere"),
            hasBootloader: lowerSet.contains("bootloader"),
            hasPayloadBin: lowerSet.contains("payload.bin")
        )
    }

    private func fetchDiskUtilInfo(for url: URL) async -> (filesystem: String?, isExternal: Bool?) {
        guard let result = try? await ProcessRunner.run(
            executable: "/usr/sbin/diskutil",
            arguments: ["info", "-plist", url.path]
        ), result.exitCode == 0,
              let data = result.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            return (nil, nil)
        }

        let fs = (plist["FilesystemName"] as? String)
            ?? (plist["FilesystemType"] as? String)
            ?? (plist["VolumeType"] as? String)
        let isInternal = plist["Internal"] as? Bool
        return (fs, isInternal.map { !$0 })
    }
}
