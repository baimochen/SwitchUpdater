import Foundation

public struct DeploymentService: Sendable {
    private let sdService = SDCardService()
    private let prepService = PackagePreparationService()

    public init() {}

    public func buildUpdatePlan(
        targetVolume: SDVolumeInfo,
        stagedRootURL: URL,
        options: DeploymentOptions
    ) throws -> UpdatePlan {
        try sdService.validateSafeTarget(targetVolume.url)

        let fm = FileManager.default
        var preserveLower = Set(options.preserveTopLevelNames.map { $0.lowercased() })
        preserveLower.formUnion(SDCardService.coreProtectedFolderNames)

        let targetEntries = try fm.contentsOfDirectory(at: targetVolume.url, includingPropertiesForKeys: nil)
        var itemsToPreserve: [String] = []
        var itemsToDelete: [String] = []

        for entry in targetEntries {
            let name = entry.lastPathComponent
            let lower = name.lowercased()
            if SDCardService.macSystemJunkTopLevelNames.contains(lower) || name.hasPrefix("._") {
                continue
            }
            if preserveLower.contains(lower) {
                itemsToPreserve.append(name)
            } else {
                itemsToDelete.append(name)
            }
        }

        let stagedEntries = try fm.contentsOfDirectory(at: stagedRootURL, includingPropertiesForKeys: nil)
        let itemsToInstall = stagedEntries
            .map(\.lastPathComponent)
            .filter { name in
                let lower = name.lowercased()
                return !SDCardService.macSystemJunkTopLevelNames.contains(lower)
                    && !name.hasPrefix("._")
                    && !preserveLower.contains(lower)
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        var preservedSubConfigs: [String] = []
        if options.preserveHekateIPLConfig {
            let hekateIni = targetVolume.url.appendingPathComponent("bootloader/hekate_ipl.ini")
            if fm.fileExists(atPath: hekateIni.path) {
                preservedSubConfigs.append("bootloader/hekate_ipl.ini")
            }
        }
        if options.preserveAtmosphereHosts {
            let hostsDir = targetVolume.url.appendingPathComponent("atmosphere/hosts")
            if fm.fileExists(atPath: hostsDir.path) {
                preservedSubConfigs.append("atmosphere/hosts")
            }
        }

        return UpdatePlan(
            targetVolume: targetVolume,
            stagedRootURL: stagedRootURL,
            itemsToPreserve: itemsToPreserve.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            itemsToDelete: itemsToDelete.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            itemsToInstall: itemsToInstall,
            preservedSubConfigs: preservedSubConfigs
        )
    }

    public func executeUpdate(
        plan: UpdatePlan,
        options: DeploymentOptions,
        progress: @Sendable (Double, String) async -> Void
    ) async throws -> CleanSummary? {
        try sdService.validateSafeTarget(plan.targetVolume.url)
        let fm = FileManager.default

        let backupDir = prepService.makeStagingDirectory(prefix: "subconfig-backup")
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: backupDir) }

        if !plan.preservedSubConfigs.isEmpty {
            await progress(0.1, "正在备份原有子配置文件...")
            for relativePath in plan.preservedSubConfigs {
                let src = plan.targetVolume.url.appendingPathComponent(relativePath)
                let dst = backupDir.appendingPathComponent(relativePath)
                if fm.fileExists(atPath: src.path) {
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    var isDir: ObjCBool = false
                    fm.fileExists(atPath: src.path, isDirectory: &isDir)
                    if isDir.boolValue {
                        try prepService.copyDirectoryCleanly(from: src, to: dst)
                    } else {
                        let data = try Data(contentsOf: src)
                        try data.write(to: dst, options: .atomic)
                    }
                }
            }
        }

        let deleteTotal = max(1, plan.itemsToDelete.count)
        for (index, itemName) in plan.itemsToDelete.enumerated() {
            let lower = itemName.lowercased()
            if SDCardService.coreProtectedFolderNames.contains(lower) {
                continue
            }
            let ratio = 0.15 + 0.25 * (Double(index + 1) / Double(deleteTotal))
            await progress(ratio, "正在移除旧文件：\(itemName)")
            let targetItem = plan.targetVolume.url.appendingPathComponent(itemName)
            if fm.fileExists(atPath: targetItem.path) {
                try fm.removeItem(at: targetItem)
            }
        }

        let installTotal = max(1, plan.itemsToInstall.count)
        for (index, itemName) in plan.itemsToInstall.enumerated() {
            let ratio = 0.4 + 0.4 * (Double(index + 1) / Double(installTotal))
            await progress(ratio, "正在无污染写入：\(itemName)")
            let src = plan.stagedRootURL.appendingPathComponent(itemName)
            let dst = plan.targetVolume.url.appendingPathComponent(itemName)

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                try prepService.copyDirectoryCleanly(from: src, to: dst)
            } else {
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                let data = try Data(contentsOf: src)
                try data.write(to: dst, options: .atomic)
            }
        }

        if !plan.preservedSubConfigs.isEmpty {
            await progress(0.85, "正在恢复保留的子配置（hekate_ipl.ini / hosts）...")
            for relativePath in plan.preservedSubConfigs {
                let src = backupDir.appendingPathComponent(relativePath)
                let dst = plan.targetVolume.url.appendingPathComponent(relativePath)
                if fm.fileExists(atPath: src.path) {
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    var isDir: ObjCBool = false
                    fm.fileExists(atPath: src.path, isDirectory: &isDir)
                    if isDir.boolValue {
                        try prepService.copyDirectoryCleanly(from: src, to: dst)
                    } else {
                        if fm.fileExists(atPath: dst.path) {
                            try fm.removeItem(at: dst)
                        }
                        let data = try Data(contentsOf: src)
                        try data.write(to: dst, options: .atomic)
                    }
                }
            }
        }

        var summary: CleanSummary?
        if options.cleanJunkAfterDeploy {
            await progress(0.92, "正在清理 macOS 隐藏垃圾与扩展属性...")
            summary = try await cleanMacJunk(
                at: plan.targetVolume.url,
                stripExtendedAttributes: options.stripExtendedAttributes
            )
        }

        await progress(0.98, "正在刷新磁盘写入缓存...")
        _ = try? await ProcessRunner.run(executable: "/bin/sync", arguments: [])
        await progress(1.0, "部署完成！")
        return summary
    }

    public func cleanMacJunk(
        at volumeURL: URL,
        stripExtendedAttributes: Bool = true
    ) async throws -> CleanSummary {
        try sdService.validateSafeTarget(volumeURL)
        let fm = FileManager.default

        let rawClean = DirectoryCleaner.removeMacJunk(at: volumeURL)

        let dotCleanResult = try? await ProcessRunner.run(
            executable: "/usr/sbin/dot_clean",
            arguments: ["-m", volumeURL.path]
        )
        let dotCleanRan = (dotCleanResult?.exitCode == 0)

        var xattrCleared = false
        if stripExtendedAttributes {
            let entries = (try? fm.contentsOfDirectory(at: volumeURL, includingPropertiesForKeys: nil)) ?? []
            var allSucceeded = true
            for entry in entries {
                let lower = entry.lastPathComponent.lowercased()
                if SDCardService.coreProtectedFolderNames.contains(lower)
                    || SDCardService.macSystemJunkTopLevelNames.contains(lower) {
                    continue
                }
                let res = try? await ProcessRunner.run(
                    executable: "/usr/bin/xattr",
                    arguments: ["-cr", entry.path]
                )
                if res?.exitCode != 0 {
                    allSucceeded = false
                }
            }
            xattrCleared = allSucceeded
        }

        _ = try? await ProcessRunner.run(executable: "/bin/sync", arguments: [])

        return CleanSummary(
            removedDotUnderscoreCount: rawClean.removedDotUnderscoreCount,
            removedDSStoreCount: rawClean.removedDSStoreCount,
            removedSystemTrashCount: rawClean.removedSystemTrashCount,
            xattrCleared: xattrCleared,
            dotCleanRan: dotCleanRan
        )
    }
}
