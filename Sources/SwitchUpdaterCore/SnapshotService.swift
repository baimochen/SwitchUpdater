import Foundation

public struct SnapshotInfo: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let createdAt: Date
    public let volumeName: String
    public let note: String
    public let backedUpItems: [String]
    public let totalBytes: Int64
    public let directoryPath: String

    public init(
        id: String,
        createdAt: Date,
        volumeName: String,
        note: String,
        backedUpItems: [String],
        totalBytes: Int64,
        directoryPath: String
    ) {
        self.id = id
        self.createdAt = createdAt
        self.volumeName = volumeName
        self.note = note
        self.backedUpItems = backedUpItems
        self.totalBytes = totalBytes
        self.directoryPath = directoryPath
    }
}

public struct SnapshotService: Sendable {
    public let snapshotsRootURL: URL
    private let sdService = SDCardService()
    private let prepService = PackagePreparationService()

    public init(snapshotsRootURL: URL? = nil) {
        if let snapshotsRootURL {
            self.snapshotsRootURL = snapshotsRootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.snapshotsRootURL = appSupport
                .appendingPathComponent("SwitchUpdater", isDirectory: true)
                .appendingPathComponent("Snapshots", isDirectory: true)
        }
    }

    public func listSnapshots() throws -> [SnapshotInfo] {
        let fm = FileManager.default
        if !fm.fileExists(atPath: snapshotsRootURL.path) {
            return []
        }

        let dirs = try fm.contentsOfDirectory(
            at: snapshotsRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var results: [SnapshotInfo] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for dir in dirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard fm.fileExists(atPath: manifestURL.path),
                  let data = try? Data(contentsOf: manifestURL),
                  let info = try? decoder.decode(SnapshotInfo.self, from: data) else {
                continue
            }
            results.append(info)
        }

        return results.sorted { $0.createdAt > $1.createdAt }
    }

    public func createSnapshot(
        from volumeURL: URL,
        volumeName: String,
        itemsToBackup: [String],
        note: String
    ) async throws -> SnapshotInfo {
        try sdService.validateSafeTarget(volumeURL)
        let fm = FileManager.default
        try fm.createDirectory(at: snapshotsRootURL, withIntermediateDirectories: true)

        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let id = "snapshot-\(formatter.string(from: now))-\(UUID().uuidString.prefix(6))"
        let snapshotDir = snapshotsRootURL.appendingPathComponent(id, isDirectory: true)
        let filesDir = snapshotDir.appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)

        var backedUp: [String] = []
        var totalBytes: Int64 = 0

        for itemName in itemsToBackup {
            let lower = itemName.lowercased()
            if SDCardService.coreProtectedFolderNames.contains(lower) ||
                SDCardService.macSystemJunkTopLevelNames.contains(lower) ||
                itemName.hasPrefix("._") {
                continue
            }

            let src = volumeURL.appendingPathComponent(itemName)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir) else { continue }

            let dst = filesDir.appendingPathComponent(itemName)
            if isDir.boolValue {
                try prepService.copyDirectoryCleanly(from: src, to: dst)
                totalBytes += directorySizeBytes(at: dst)
            } else {
                let data = try Data(contentsOf: src)
                try data.write(to: dst, options: .atomic)
                totalBytes += Int64(data.count)
            }
            backedUp.append(itemName)
        }

        let info = SnapshotInfo(
            id: id,
            createdAt: now,
            volumeName: volumeName,
            note: note,
            backedUpItems: backedUp.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            totalBytes: totalBytes,
            directoryPath: snapshotDir.path
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(info)
        try manifestData.write(to: snapshotDir.appendingPathComponent("manifest.json"), options: .atomic)

        return info
    }

    public func restoreSnapshot(
        _ snapshot: SnapshotInfo,
        to volumeURL: URL,
        preserveTopLevelNames: Set<String>,
        progress: @Sendable (Double, String) async -> Void = { _, _ in }
    ) async throws -> CleanSummary? {
        try sdService.validateSafeTarget(volumeURL)
        let filesDir = URL(fileURLWithPath: snapshot.directoryPath).appendingPathComponent("files", isDirectory: true)
        guard FileManager.default.fileExists(atPath: filesDir.path) else {
            throw SwitchUpdaterError.missingSource("快照文件目录不存在：\(filesDir.path)")
        }

        let volumeInfo = await sdService.inspectCustomFolder(at: volumeURL)
        let deploy = DeploymentService()
        let options = DeploymentOptions(
            preserveTopLevelNames: preserveTopLevelNames,
            preserveHekateIPLConfig: false,
            preserveAtmosphereHosts: false,
            cleanJunkAfterDeploy: true,
            stripExtendedAttributes: true
        )

        let plan = try deploy.buildUpdatePlan(
            targetVolume: volumeInfo,
            stagedRootURL: filesDir,
            options: options
        )
        return try await deploy.executeUpdate(plan: plan, options: options, progress: progress)
    }

    public func deleteSnapshot(_ snapshot: SnapshotInfo) throws {
        let dir = URL(fileURLWithPath: snapshot.directoryPath)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    private func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: []
        ) else {
            return 0
        }
        var total: Int64 = 0
        while let fileURL = enumerator.nextObject() as? URL {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }
}
