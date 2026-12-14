import Foundation

public struct PackagePreparationService: Sendable {
    public static let cfwRootMarkers: Set<String> = [
        "atmosphere",
        "bootloader",
        "payload.bin",
        "hbmenu.nro"
    ]

    public static let ignorableDirectoryNames: Set<String> = [
        "__macosx",
        ".ds_store",
        ".trashes",
        ".spotlight-v100",
        ".fseventsd",
        ".git"
    ]

    public init() {}

    public func prepareLocalPackage(from sourceURL: URL) async throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw SwitchUpdaterError.missingSource(sourceURL.path)
        }

        let stagingRoot = makeStagingDirectory(prefix: "local")
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        if isDir.boolValue {
            try copyDirectoryCleanly(from: sourceURL, to: stagingRoot)
        } else {
            let ext = sourceURL.pathExtension.lowercased()
            switch ext {
            case "zip":
                try await ProcessRunner.runChecked(
                    executable: "/usr/bin/unzip",
                    arguments: ["-qq", "-o", sourceURL.path, "-d", stagingRoot.path]
                )
            case "7z", "rar":
                try await extractMultiFormatArchive(at: sourceURL, to: stagingRoot)
            default:
                try? fm.removeItem(at: stagingRoot)
                throw SwitchUpdaterError.unsupportedArchive("目前支持 .zip / .7z / .rar 压缩包或已解压文件夹（收到 .\(ext)）。")
            }
        }

        try await sanitizeDirectory(at: stagingRoot)
        let resolvedRoot = try resolveCFWRoot(in: stagingRoot)

        // Normalize into a flat staging folder if nested wrappers were unwrapped
        if resolvedRoot.standardizedFileURL != stagingRoot.standardizedFileURL {
            let normalizedRoot = makeStagingDirectory(prefix: "normalized")
            try fm.createDirectory(at: normalizedRoot, withIntermediateDirectories: true)
            try copyDirectoryCleanly(from: resolvedRoot, to: normalizedRoot)
            try? fm.removeItem(at: stagingRoot)
            try await sanitizeDirectory(at: normalizedRoot)
            return normalizedRoot
        }

        return stagingRoot
    }

    public func resolveCFWRoot(in directoryURL: URL, maxDepth: Int = 4) throws -> URL {
        var current = directoryURL
        let fm = FileManager.default

        for _ in 0...maxDepth {
            let entries = try fm.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ).filter { entry in
                let lower = entry.lastPathComponent.lowercased()
                return !Self.ignorableDirectoryNames.contains(lower) && !entry.lastPathComponent.hasPrefix("._")
            }

            let names = Set(entries.map { $0.lastPathComponent.lowercased() })
            if !names.isDisjoint(with: Self.cfwRootMarkers) {
                return current
            }

            let subdirs = entries.filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            }
            if subdirs.count == 1 && entries.count == 1 {
                current = subdirs[0]
            } else {
                break
            }
        }

        throw SwitchUpdaterError.invalidCFWPackage("未在更新包中找到 atmosphere、bootloader 或 payload.bin 目录。")
    }

    public func makeStagingDirectory(prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SwitchUpdater-\(prefix)-\(UUID().uuidString)", isDirectory: true)
    }

    public func copyDirectoryCleanly(from sourceDir: URL, to destinationDir: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: destinationDir.path) {
            try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        }

        let entries = try fm.contentsOfDirectory(
            at: sourceDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        )

        for entry in entries {
            let name = entry.lastPathComponent
            let lower = name.lowercased()
            if Self.ignorableDirectoryNames.contains(lower) || name.hasPrefix("._") {
                continue
            }

            let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                continue
            }

            let dest = destinationDir.appendingPathComponent(name)
            if values.isDirectory == true {
                try copyDirectoryCleanly(from: entry, to: dest)
            } else {
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                // Read raw bytes and write cleanly so macOS FinderInfo / xattr / resource forks never carry over
                let data = try Data(contentsOf: entry)
                try data.write(to: dest, options: .atomic)
            }
        }
    }

    public func sanitizeDirectory(at rootURL: URL) async throws {
        _ = DirectoryCleaner.removeMacJunk(at: rootURL)
        _ = try? await ProcessRunner.run(executable: "/usr/bin/xattr", arguments: ["-cr", rootURL.path])
    }

    private func extractMultiFormatArchive(at archiveURL: URL, to destinationURL: URL) async throws {
        let fm = FileManager.default
        let unarCandidates = ["/opt/homebrew/bin/unar", "/usr/local/bin/unar"]
        if let unar = unarCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            try await ProcessRunner.runChecked(
                executable: unar,
                arguments: ["-q", "-f", "-o", destinationURL.path, archiveURL.path]
            )
            return
        }

        let sevenZipCandidates = [
            "/opt/homebrew/bin/7zz",
            "/usr/local/bin/7zz",
            "/opt/homebrew/bin/7z",
            "/usr/local/bin/7z"
        ]
        if let sevenZip = sevenZipCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            try await ProcessRunner.runChecked(
                executable: sevenZip,
                arguments: ["x", "-y", "-o\(destinationURL.path)", archiveURL.path]
            )
            return
        }

        // Fallback to bsdtar for .7z if supported
        if archiveURL.pathExtension.lowercased() == "7z",
           let res = try? await ProcessRunner.run(
               executable: "/usr/bin/tar",
               arguments: ["-xf", archiveURL.path, "-C", destinationURL.path]
           ),
           res.exitCode == 0 {
            return
        }

        throw SwitchUpdaterError.unsupportedArchive(
            "解压 .\(archiveURL.pathExtension) 需要安装 unar 或 7zip（可在终端运行 brew install unar）。"
        )
    }
}
