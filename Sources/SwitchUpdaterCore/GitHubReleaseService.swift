import Foundation

public struct GitHubReleaseService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLatestAtmosphere(includePreReleases: Bool = true) async throws -> GitHubReleaseInfo {
        let releases = try await fetchReleases(owner: "Atmosphere-NX", repo: "Atmosphere")
        let filtered = includePreReleases ? releases : releases.filter { !$0.isPreRelease }
        guard let latest = filtered.first else {
            throw SwitchUpdaterError.assetNotFound("未找到 Atmosphère 发布版本。")
        }
        return latest
    }

    public func fetchLatestHekate(includePreReleases: Bool = false) async throws -> GitHubReleaseInfo {
        let releases = try await fetchReleases(owner: "CTCaer", repo: "hekate")
        let filtered = includePreReleases ? releases : releases.filter { !$0.isPreRelease }
        guard let latest = filtered.first ?? releases.first else {
            throw SwitchUpdaterError.assetNotFound("未找到 Hekate 发布版本。")
        }
        return latest
    }

    public func fetchLatestRelease(
        owner: String,
        repo: String,
        includePreReleases: Bool = true
    ) async throws -> GitHubReleaseInfo {
        let releases = try await fetchReleases(owner: owner, repo: repo)
        let filtered = includePreReleases ? releases : releases.filter { !$0.isPreRelease }
        guard let latest = filtered.first ?? releases.first else {
            throw SwitchUpdaterError.assetNotFound("未找到 \(owner)/\(repo) 的发布版本。")
        }
        return latest
    }

    public func matchingArchiveAssets(
        in release: GitHubReleaseInfo,
        keyword: String?
    ) -> [GitHubAssetInfo] {
        let archiveAssets = release.assets.filter { asset in
            let lower = asset.name.lowercased()
            return lower.hasSuffix(".zip") || lower.hasSuffix(".7z") || lower.hasSuffix(".rar")
        }
        let trimmed = keyword?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard !trimmed.isEmpty else {
            return archiveAssets
        }
        let matched = archiveAssets.filter { $0.name.lowercased().contains(trimmed) }
        return matched.isEmpty ? archiveAssets : matched
    }

    public func prepareCustomPackArchive(
        from archiveDownloadURL: URL,
        fileName: String,
        mirrorPrefix: String,
        progressHandler: @Sendable (String) async -> Void
    ) async throws -> URL {
        let prep = PackagePreparationService()
        let downloadDir = prep.makeStagingDirectory(prefix: "pack-dl")
        let fm = FileManager.default
        try fm.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadDir) }

        let safeFileName = fileName.isEmpty ? archiveDownloadURL.lastPathComponent : fileName
        let localArchive = downloadDir.appendingPathComponent(safeFileName)
        let targetURL = applyMirror(archiveDownloadURL, prefix: mirrorPrefix)

        await progressHandler("正在下载整合包：\(safeFileName)...")
        try await downloadFile(from: targetURL, to: localArchive)

        await progressHandler("正在解压、剥离嵌套目录并清除 Mac 隐藏文件...")
        return try await prep.prepareLocalPackage(from: localArchive)
    }

    public func prepareOfficialBundle(
        selection: OfficialBundleSelection,
        progressHandler: @Sendable (String) async -> Void
    ) async throws -> URL {
        let prep = PackagePreparationService()
        let stagingRoot = prep.makeStagingDirectory(prefix: "github")
        let downloadDir = prep.makeStagingDirectory(prefix: "downloads")
        let fm = FileManager.default
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadDir) }

        guard let atmoZipAsset = selection.atmosphereRelease.assets.first(where: {
            $0.name.lowercased().hasPrefix("atmosphere-") && $0.name.lowercased().hasSuffix(".zip")
        }) else {
            throw SwitchUpdaterError.assetNotFound("Atmosphère 发布中缺少 atmosphere-*.zip")
        }

        let fuseeAsset = selection.atmosphereRelease.assets.first(where: {
            $0.name.lowercased() == "fusee.bin"
        })

        guard let hekateZipAsset = selection.hekateRelease.assets.first(where: {
            $0.name.lowercased().hasPrefix("hekate_ctcaer_") && $0.name.lowercased().hasSuffix(".zip")
        }) else {
            throw SwitchUpdaterError.assetNotFound("Hekate 发布中缺少 hekate_ctcaer_*.zip")
        }

        await progressHandler("正在下载 \(atmoZipAsset.name)...")
        let atmoZipLocal = downloadDir.appendingPathComponent(atmoZipAsset.name)
        try await downloadFile(from: applyMirror(atmoZipAsset.downloadURL, prefix: selection.mirrorPrefix), to: atmoZipLocal)

        var fuseeLocal: URL?
        if let fuseeAsset {
            await progressHandler("正在下载 \(fuseeAsset.name)...")
            let dest = downloadDir.appendingPathComponent("fusee.bin")
            try await downloadFile(from: applyMirror(fuseeAsset.downloadURL, prefix: selection.mirrorPrefix), to: dest)
            fuseeLocal = dest
        }

        await progressHandler("正在下载 \(hekateZipAsset.name)...")
        let hekateZipLocal = downloadDir.appendingPathComponent(hekateZipAsset.name)
        try await downloadFile(from: applyMirror(hekateZipAsset.downloadURL, prefix: selection.mirrorPrefix), to: hekateZipLocal)

        await progressHandler("正在解压并合并 Atmosphère 与 Hekate...")
        try await ProcessRunner.runChecked(
            executable: "/usr/bin/unzip",
            arguments: ["-qq", "-o", atmoZipLocal.path, "-d", stagingRoot.path]
        )
        try await ProcessRunner.runChecked(
            executable: "/usr/bin/unzip",
            arguments: ["-qq", "-o", hekateZipLocal.path, "-d", stagingRoot.path]
        )

        if let fuseeLocal {
            let payloadsDir = stagingRoot.appendingPathComponent("bootloader/payloads", isDirectory: true)
            try fm.createDirectory(at: payloadsDir, withIntermediateDirectories: true)
            let destFusee = payloadsDir.appendingPathComponent("fusee.bin")
            if fm.fileExists(atPath: destFusee.path) {
                try fm.removeItem(at: destFusee)
            }
            try fm.copyItem(at: fuseeLocal, to: destFusee)
        }

        if selection.copyHekateAsPayloadBin {
            let rootEntries = try fm.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: nil)
            if let hekateBin = rootEntries.first(where: {
                let name = $0.lastPathComponent.lowercased()
                return name.hasPrefix("hekate_ctcaer_") && name.hasSuffix(".bin")
            }) {
                let payloadDest = stagingRoot.appendingPathComponent("payload.bin")
                if fm.fileExists(atPath: payloadDest.path) {
                    try fm.removeItem(at: payloadDest)
                }
                try fm.copyItem(at: hekateBin, to: payloadDest)
            }
        }

        try await prep.sanitizeDirectory(at: stagingRoot)
        return stagingRoot
    }

    private func fetchReleases(owner: String, repo: String) async throws -> [GitHubReleaseInfo] {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=10") else {
            throw SwitchUpdaterError.networkError("无效的 GitHub 仓库地址")
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SwitchUpdater-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw SwitchUpdaterError.networkError("GitHub API 返回状态码 \(code)（\(owner)/\(repo)）")
        }

        let decoded = try JSONDecoder().decode([RawGitHubRelease].self, from: data)
        return decoded.compactMap { raw in
            guard let htmlURL = URL(string: raw.htmlURL) else { return nil }
            let assets = raw.assets.compactMap { asset -> GitHubAssetInfo? in
                guard let downloadURL = URL(string: asset.browserDownloadURL) else { return nil }
                return GitHubAssetInfo(id: asset.id, name: asset.name, downloadURL: downloadURL, size: asset.size)
            }
            return GitHubReleaseInfo(
                id: raw.id,
                tagName: raw.tagName,
                name: raw.name ?? raw.tagName,
                isPreRelease: raw.prerelease,
                publishedAt: raw.publishedAt ?? "",
                htmlURL: htmlURL,
                assets: assets
            )
        }
    }

    private func downloadFile(from url: URL, to destination: URL) async throws {
        var request = URLRequest(url: url)
        request.setValue("SwitchUpdater-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120

        let (tempURL, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw SwitchUpdaterError.networkError("下载失败（HTTP \(code)）：\(url.absoluteString)")
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempURL, to: destination)
    }

    public func applyMirror(_ url: URL, prefix: String) -> URL {
        let host = url.host?.lowercased() ?? ""
        let isGitHubHost = host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix("githubusercontent.com")
        guard isGitHubHost else { return url }

        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return url }
        let normalizedPrefix = trimmed.hasSuffix("/") ? trimmed : "\(trimmed)/"
        if let mirrored = URL(string: "\(normalizedPrefix)\(url.absoluteString)") {
            return mirrored
        }
        return url
    }
}

private struct RawGitHubRelease: Decodable {
    let id: Int
    let tagName: String
    let name: String?
    let prerelease: Bool
    let publishedAt: String?
    let htmlURL: String
    let assets: [RawGitHubAsset]

    enum CodingKeys: String, CodingKey {
        case id
        case tagName = "tag_name"
        case name
        case prerelease
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case assets
    }
}

private struct RawGitHubAsset: Decodable {
    let id: Int
    let name: String
    let browserDownloadURL: String
    let size: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}
