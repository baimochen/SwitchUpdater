import Foundation

public enum ThemeSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case themezerPopularPacks = "themezerPopularPacks"
    case themezerTrendingPacks = "themezerTrendingPacks"
    case themezerLatestPacks = "themezerLatestPacks"
    case themezerMostSavedPacks = "themezerMostSavedPacks"
    case themezerSingleThemes = "themezerSingleThemes"
    case themezerHexList = "themezerHexList"
    case directThemeArchive = "directThemeArchive"

    public var id: String { rawValue }
}

public struct ThemeSourceDefinition: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var kind: ThemeSourceKind
    public var hexIds: [String]?
    public var directURL: String?
    public var thumbnailURL: String?
    public var homepageURL: String?
    public var isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        description: String,
        kind: ThemeSourceKind,
        hexIds: [String]? = nil,
        directURL: String? = nil,
        thumbnailURL: String? = nil,
        homepageURL: String? = nil,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.kind = kind
        self.hexIds = hexIds
        self.directURL = directURL
        self.thumbnailURL = thumbnailURL
        self.homepageURL = homepageURL
        self.isBuiltIn = isBuiltIn
    }
}

public enum SwitchThemeTargetFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL"
    case residentMenu = "ResidentMenu"
    case entrance = "Entrance"
    case flaunch = "Flaunch"
    case set = "Set"
    case myPage = "MyPage"
    case psl = "Psl"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部页面"
        case .residentMenu: return "主界面 (Home)"
        case .entrance: return "锁屏 (Lock)"
        case .flaunch: return "全部应用"
        case .set: return "系统设置"
        case .myPage: return "个人页面"
        case .psl: return "选人界面"
        }
    }
}

public struct SwitchSubThemeItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let target: String
    public let thumbnailURL: URL?
    public let previewURL: URL?
    public let downloadURL: URL?

    public init(
        id: String,
        name: String,
        target: String,
        thumbnailURL: URL?,
        previewURL: URL?,
        downloadURL: URL?
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.thumbnailURL = thumbnailURL
        self.previewURL = previewURL
        self.downloadURL = downloadURL
    }
}

public struct SwitchThemeItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let author: String
    public let description: String
    public let downloadCount: Int
    public let saveCount: Int
    public let isPack: Bool
    public let target: String?
    public let thumbnailURL: URL?
    public let previewURL: URL?
    public let downloadURL: URL?
    public let pageURL: URL?
    public let subThemes: [SwitchSubThemeItem]

    public init(
        id: String,
        name: String,
        author: String,
        description: String,
        downloadCount: Int,
        saveCount: Int,
        isPack: Bool,
        target: String?,
        thumbnailURL: URL?,
        previewURL: URL?,
        downloadURL: URL?,
        pageURL: URL?,
        subThemes: [SwitchSubThemeItem]
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.description = description
        self.downloadCount = downloadCount
        self.saveCount = saveCount
        self.isPack = isPack
        self.target = target
        self.thumbnailURL = thumbnailURL
        self.previewURL = previewURL
        self.downloadURL = downloadURL
        self.pageURL = pageURL
        self.subThemes = subThemes
    }
}

public struct ThemeSourceStore: Sendable {
    public static let builtInSources: [ThemeSourceDefinition] = [
        ThemeSourceDefinition(
            id: "themezer-popular-packs",
            name: "Themezer 热门主题包",
            description: "按总下载量排序的完整 Switch 主题合集（包含主界面/锁屏/设置等全套页面）",
            kind: .themezerPopularPacks,
            homepageURL: "https://themezer.net/switch/packs",
            isBuiltIn: true
        ),
        ThemeSourceDefinition(
            id: "themezer-trending-packs",
            name: "Themezer 近期流行趋势",
            description: "近期社区最火热的 Switch 主题合集",
            kind: .themezerTrendingPacks,
            homepageURL: "https://themezer.net/switch/packs",
            isBuiltIn: true
        ),
        ThemeSourceDefinition(
            id: "themezer-latest-packs",
            name: "Themezer 最新发布主题包",
            description: "社区最新上传的 Switch 主题包",
            kind: .themezerLatestPacks,
            homepageURL: "https://themezer.net/switch/packs",
            isBuiltIn: true
        ),
        ThemeSourceDefinition(
            id: "themezer-saved-packs",
            name: "Themezer 最多收藏精选",
            description: "社区高口碑收藏量最高的 Switch 主题合集",
            kind: .themezerMostSavedPacks,
            homepageURL: "https://themezer.net/switch/packs",
            isBuiltIn: true
        ),
        ThemeSourceDefinition(
            id: "themezer-single-themes",
            name: "Themezer 单页主题库",
            description: "可按主界面、锁屏、系统设置等页面单独挑选主题",
            kind: .themezerSingleThemes,
            homepageURL: "https://themezer.net/switch/themes",
            isBuiltIn: true
        )
    ]

    public let configFileURL: URL

    public init(configDirectoryURL: URL? = nil) {
        let dir: URL
        if let configDirectoryURL {
            dir = configDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            dir = appSupport.appendingPathComponent("SwitchUpdater", isDirectory: true)
        }
        self.configFileURL = dir.appendingPathComponent("theme_sources.json")
    }

    public func loadSources() throws -> [ThemeSourceDefinition] {
        let fm = FileManager.default
        let dir = configFileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: configFileURL.path) {
            try saveSources(Self.builtInSources)
            return Self.builtInSources
        }
        let data = try Data(contentsOf: configFileURL)
        var loaded = try JSONDecoder().decode([ThemeSourceDefinition].self, from: data)
        // Migrate away from deprecated 3-digit hexId placeholder if present
        loaded.removeAll { $0.id == "chroma-github-collection" && $0.isBuiltIn }
        let existingIDs = Set(loaded.map(\.id))
        var changed = false
        for builtIn in Self.builtInSources where !existingIDs.contains(builtIn.id) {
            loaded.append(builtIn)
            changed = true
        }
        if loaded.isEmpty {
            loaded = Self.builtInSources
            changed = true
        }
        if changed {
            try? saveSources(loaded)
        }
        return loaded
    }

    public func saveSources(_ sources: [ThemeSourceDefinition]) throws {
        let dir = configFileURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sources)
        try data.write(to: configFileURL, options: .atomic)
    }
}

public struct ThemeService: Sendable {
    private static let themezerEndpoint = URL(string: "https://api.themezer.net/graphql")!
    private let session: URLSession
    private let sdService = SDCardService()
    private let prepService = PackagePreparationService()

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchThemes(
        source: ThemeSourceDefinition,
        query: String = "",
        page: Int = 1,
        limit: Int = 24,
        targetFilter: SwitchThemeTargetFilter = .all
    ) async throws -> [SwitchThemeItem] {
        switch source.kind {
        case .themezerPopularPacks:
            return try await queryThemezerPacks(query: query, page: page, limit: limit, sort: "DOWNLOADS")
        case .themezerTrendingPacks:
            return try await queryThemezerPacks(query: query, page: page, limit: limit, sort: "TRENDING")
        case .themezerLatestPacks:
            return try await queryThemezerPacks(query: query, page: page, limit: limit, sort: "CREATED")
        case .themezerMostSavedPacks:
            return try await queryThemezerPacks(query: query, page: page, limit: limit, sort: "SAVES")
        case .themezerSingleThemes:
            return try await queryThemezerSingleThemes(query: query, page: page, limit: limit, target: targetFilter)
        case .themezerHexList:
            let ids = source.hexIds ?? []
            var items: [SwitchThemeItem] = []
            for hexId in ids {
                if let pack = try? await queryThemezerPack(hexId: hexId) {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        pack.name.localizedCaseInsensitiveContains(query) ||
                        pack.description.localizedCaseInsensitiveContains(query) {
                        items.append(pack)
                    }
                }
            }
            return items
        case .directThemeArchive:
            guard let urlStr = source.directURL, let url = URL(string: urlStr) else {
                return []
            }
            return [
                SwitchThemeItem(
                    id: source.id,
                    name: source.name,
                    author: "自定义来源",
                    description: source.description,
                    downloadCount: 0,
                    saveCount: 0,
                    isPack: true,
                    target: nil,
                    thumbnailURL: source.thumbnailURL.flatMap(URL.init(string:)),
                    previewURL: source.thumbnailURL.flatMap(URL.init(string:)),
                    downloadURL: url,
                    pageURL: source.homepageURL.flatMap(URL.init(string:)),
                    subThemes: []
                )
            ]
        }
    }

    public func downloadAndStageTheme(_ theme: SwitchThemeItem) async throws -> URL {
        guard let downloadURL = theme.downloadURL else {
            throw SwitchUpdaterError.missingSource("该主题没有有效的下载地址")
        }

        let fm = FileManager.default
        let downloadDir = prepService.makeStagingDirectory(prefix: "theme-dl")
        let themeFolderName = sanitizeFileName(theme.name)
        let stagedRoot = prepService.makeStagingDirectory(prefix: "theme-stage")
        let targetThemeDir = stagedRoot.appendingPathComponent(themeFolderName, isDirectory: true)

        try fm.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: targetThemeDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: downloadDir) }

        var request = URLRequest(url: downloadURL)
        request.setValue("SwitchUpdater-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60

        let (tempURL, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw SwitchUpdaterError.networkError("下载主题失败（HTTP \(code)）")
        }

        let suggestedName = response.suggestedFilename ?? downloadURL.lastPathComponent
        let ext = (suggestedName as NSString).pathExtension.lowercased()

        if ext == "nxtheme" {
            let cleanName = suggestedName.hasSuffix(".nxtheme") ? suggestedName : "\(themeFolderName).nxtheme"
            let dest = targetThemeDir.appendingPathComponent(cleanName)
            let data = try Data(contentsOf: tempURL)
            try data.write(to: dest, options: .atomic)
            try? fm.removeItem(at: tempURL)
        } else {
            let archiveFile = downloadDir.appendingPathComponent(suggestedName.isEmpty ? "theme.zip" : suggestedName)
            try fm.moveItem(at: tempURL, to: archiveFile)
            try await ProcessRunner.runChecked(
                executable: "/usr/bin/unzip",
                arguments: ["-qq", "-o", archiveFile.path, "-d", targetThemeDir.path]
            )
            _ = DirectoryCleaner.removeMacJunk(at: targetThemeDir)
        }

        try await prepService.sanitizeDirectory(at: stagedRoot)
        return stagedRoot
    }

    public func stageLocalTheme(from sourceURL: URL) async throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw SwitchUpdaterError.missingSource(sourceURL.path)
        }

        let stagedRoot = prepService.makeStagingDirectory(prefix: "local-theme")
        try fm.createDirectory(at: stagedRoot, withIntermediateDirectories: true)

        if isDir.boolValue {
            let dest = stagedRoot.appendingPathComponent(sanitizeFileName(sourceURL.lastPathComponent), isDirectory: true)
            try prepService.copyDirectoryCleanly(from: sourceURL, to: dest)
            try await prepService.sanitizeDirectory(at: stagedRoot)
            return stagedRoot
        }

        let ext = sourceURL.pathExtension.lowercased()
        let baseName = sanitizeFileName(sourceURL.deletingPathExtension().lastPathComponent)

        if ext == "nxtheme" {
            let folder = stagedRoot.appendingPathComponent(baseName, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try Data(contentsOf: sourceURL)
            try data.write(to: folder.appendingPathComponent(sourceURL.lastPathComponent), options: .atomic)
            try await prepService.sanitizeDirectory(at: stagedRoot)
            return stagedRoot
        }

        if ext == "zip" {
            let extractDir = stagedRoot.appendingPathComponent(baseName, isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try await ProcessRunner.runChecked(
                executable: "/usr/bin/unzip",
                arguments: ["-qq", "-o", sourceURL.path, "-d", extractDir.path]
            )
            try await prepService.sanitizeDirectory(at: stagedRoot)
            return stagedRoot
        }

        if ext == "7z" || ext == "rar" {
            let extractDir = stagedRoot.appendingPathComponent(baseName, isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let unarCandidates = ["/opt/homebrew/bin/unar", "/usr/local/bin/unar"]
            if let unar = unarCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
                try await ProcessRunner.runChecked(
                    executable: unar,
                    arguments: ["-q", "-f", "-o", extractDir.path, sourceURL.path]
                )
                try await prepService.sanitizeDirectory(at: stagedRoot)
                return stagedRoot
            }
        }

        try? fm.removeItem(at: stagedRoot)
        throw SwitchUpdaterError.unsupportedArchive("本地主题支持 .nxtheme、.zip、.7z/.rar 或主题文件夹（收到 .\(ext)）。")
    }

    public func installLocalThemeToSDCard(from sourceURL: URL, volumeURL: URL) async throws -> URL {
        try sdService.validateSafeTarget(volumeURL)
        let stagedRoot = try await stageLocalTheme(from: sourceURL)
        defer { try? FileManager.default.removeItem(at: stagedRoot) }
        return try await copyStagedThemeFoldersToSD(stagedRoot: stagedRoot, volumeURL: volumeURL)
    }

    public func installThemeToSDCard(_ theme: SwitchThemeItem, volumeURL: URL) async throws -> URL {
        try sdService.validateSafeTarget(volumeURL)
        let stagedRoot = try await downloadAndStageTheme(theme)
        defer { try? FileManager.default.removeItem(at: stagedRoot) }
        return try await copyStagedThemeFoldersToSD(stagedRoot: stagedRoot, volumeURL: volumeURL)
    }

    private func copyStagedThemeFoldersToSD(stagedRoot: URL, volumeURL: URL) async throws -> URL {
        let themesRoot = volumeURL.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesRoot, withIntermediateDirectories: true)

        let entries = try FileManager.default.contentsOfDirectory(at: stagedRoot, includingPropertiesForKeys: nil)
        guard let folder = entries.first else {
            throw SwitchUpdaterError.invalidCFWPackage("主题包中未包含有效文件")
        }

        let dest = themesRoot.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        try prepService.copyDirectoryCleanly(from: folder, to: dest)
        _ = DirectoryCleaner.removeMacJunk(at: dest)
        _ = try? await ProcessRunner.run(executable: "/usr/bin/xattr", arguments: ["-cr", dest.path])
        _ = try? await ProcessRunner.run(executable: "/bin/sync", arguments: [])
        return dest
    }

    public func installNXThemesInstallerToSDCard(
        volumeURL: URL,
        mirrorPrefix: String = "https://ghfast.top/"
    ) async throws -> URL {
        try sdService.validateSafeTarget(volumeURL)
        let nroURL = try await resolveOrDownloadNXThemesInstaller(mirrorPrefix: mirrorPrefix)

        let switchDir = volumeURL.appendingPathComponent("switch", isDirectory: true)
        try FileManager.default.createDirectory(at: switchDir, withIntermediateDirectories: true)

        let dest = switchDir.appendingPathComponent("NXThemesInstaller.nro")
        let data = try Data(contentsOf: nroURL)
        try data.write(to: dest, options: .atomic)
        _ = try? await ProcessRunner.run(executable: "/usr/bin/xattr", arguments: ["-cr", dest.path])
        _ = try? await ProcessRunner.run(executable: "/bin/sync", arguments: [])
        return dest
    }

    public func resolveOrDownloadNXThemesInstaller(mirrorPrefix: String = "https://ghfast.top/") async throws -> URL {
        let fm = FileManager.default
        let downloadsNro = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/NXThemesInstaller.nro")
        if fm.fileExists(atPath: downloadsNro.path),
           let attrs = try? fm.attributesOfItem(atPath: downloadsNro.path),
           let size = attrs[.size] as? Int64, size > 100_000 {
            return downloadsNro
        }

        let rawURL = URL(string: "https://github.com/exelix11/SwitchThemeInjector/releases/latest/download/NXThemesInstaller.nro")!
        let targetURL = GitHubReleaseService().applyMirror(rawURL, prefix: mirrorPrefix)

        var request = URLRequest(url: targetURL)
        request.setValue("SwitchUpdater-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60

        let (tempURL, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw SwitchUpdaterError.networkError("下载 NXThemesInstaller.nro 失败（HTTP \(code)）")
        }

        if fm.fileExists(atPath: downloadsNro.path) {
            try fm.removeItem(at: downloadsNro)
        }
        try fm.moveItem(at: tempURL, to: downloadsNro)
        return downloadsNro
    }

    private func queryThemezerPacks(
        query: String,
        page: Int,
        limit: Int,
        sort: String
    ) async throws -> [SwitchThemeItem] {
        let safePage = max(1, page)
        let safeLimit = max(1, limit)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let gql = """
        query($page: PositiveInt!, $limit: PositiveInt!, $sort: ItemSort!, $query: String) {
          switch {
            packs(isNSFW: false, paginationArgs: { page: $page, limit: $limit }, sort: $sort, order: DESC, query: $query) {
              nodes {
                hexId
                name
                description
                downloadCount
                saveCount
                downloadUrl
                pageUrl
                creator { username }
                collagePreview { thumbUrl sdUrl }
                themes {
                  hexId
                  name
                  target
                  downloadUrl
                  preview { thumbUrl sdUrl }
                }
              }
            }
          }
        }
        """
        var vars: [String: Any] = [
            "page": safePage,
            "limit": safeLimit,
            "sort": sort
        ]
        if !trimmedQuery.isEmpty {
            vars["query"] = trimmedQuery
        }

        let json = try await executeGraphQL(query: gql, variables: vars)
        guard let dataObj = json["data"] as? [String: Any],
              let switchObj = dataObj["switch"] as? [String: Any],
              let packsObj = switchObj["packs"] as? [String: Any],
              let nodes = packsObj["nodes"] as? [[String: Any]] else {
            throw SwitchUpdaterError.networkError("Themezer 返回数据结构异常")
        }
        return nodes.compactMap(parsePackNode)
    }

    private func queryThemezerPack(hexId: String) async throws -> SwitchThemeItem? {
        let gql = """
        query($hexId: Hexadecimal!) {
          switch {
            pack(hexId: $hexId) {
              hexId
              name
              description
              downloadCount
              saveCount
              downloadUrl
              pageUrl
              creator { username }
              collagePreview { thumbUrl sdUrl }
              themes {
                hexId
                name
                target
                downloadUrl
                preview { thumbUrl sdUrl }
              }
            }
          }
        }
        """
        let json = try await executeGraphQL(query: gql, variables: ["hexId": hexId])
        guard let dataObj = json["data"] as? [String: Any],
              let switchObj = dataObj["switch"] as? [String: Any],
              let packNode = switchObj["pack"] as? [String: Any] else {
            return nil
        }
        return parsePackNode(packNode)
    }

    private func queryThemezerSingleThemes(
        query: String,
        page: Int,
        limit: Int,
        target: SwitchThemeTargetFilter
    ) async throws -> [SwitchThemeItem] {
        let safePage = max(1, page)
        let safeLimit = max(1, limit)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let gql = """
        query($page: PositiveInt!, $limit: PositiveInt!, $query: String, $target: Target) {
          switch {
            themes(isNSFW: false, paginationArgs: { page: $page, limit: $limit }, sort: DOWNLOADS, order: DESC, query: $query, target: $target) {
              nodes {
                hexId
                name
                description
                downloadCount
                saveCount
                target
                downloadUrl
                pageUrl
                creator { username }
                preview { thumbUrl sdUrl }
              }
            }
          }
        }
        """
        var vars: [String: Any] = [
            "page": safePage,
            "limit": safeLimit
        ]
        if !trimmedQuery.isEmpty {
            vars["query"] = trimmedQuery
        }
        if target != .all {
            vars["target"] = target.rawValue
        }

        let json = try await executeGraphQL(query: gql, variables: vars)
        guard let dataObj = json["data"] as? [String: Any],
              let switchObj = dataObj["switch"] as? [String: Any],
              let themesObj = switchObj["themes"] as? [String: Any],
              let nodes = themesObj["nodes"] as? [[String: Any]] else {
            throw SwitchUpdaterError.networkError("Themezer 单页主题返回数据异常")
        }

        return nodes.compactMap { node in
            guard let hexId = node["hexId"] as? String,
                  let name = node["name"] as? String else { return nil }
            let creator = (node["creator"] as? [String: Any])?["username"] as? String ?? "未知作者"
            let preview = node["preview"] as? [String: Any]
            let thumb = (preview?["thumbUrl"] as? String).flatMap(URL.init(string:))
            let sd = (preview?["sdUrl"] as? String).flatMap(URL.init(string:))

            return SwitchThemeItem(
                id: hexId,
                name: name,
                author: creator,
                description: node["description"] as? String ?? "",
                downloadCount: node["downloadCount"] as? Int ?? 0,
                saveCount: node["saveCount"] as? Int ?? 0,
                isPack: false,
                target: node["target"] as? String,
                thumbnailURL: thumb ?? sd,
                previewURL: sd ?? thumb,
                downloadURL: (node["downloadUrl"] as? String).flatMap(URL.init(string:)),
                pageURL: (node["pageUrl"] as? String).flatMap(URL.init(string:)),
                subThemes: []
            )
        }
    }

    private func parsePackNode(_ node: [String: Any]) -> SwitchThemeItem? {
        guard let hexId = node["hexId"] as? String,
              let name = node["name"] as? String else { return nil }
        let creator = (node["creator"] as? [String: Any])?["username"] as? String ?? "未知作者"
        let collage = node["collagePreview"] as? [String: Any]
        let thumb = (collage?["thumbUrl"] as? String).flatMap(URL.init(string:))
        let sd = (collage?["sdUrl"] as? String).flatMap(URL.init(string:))

        let rawSubs = node["themes"] as? [[String: Any]] ?? []
        let subThemes: [SwitchSubThemeItem] = rawSubs.compactMap { sub in
            guard let subId = sub["hexId"] as? String,
                  let subName = sub["name"] as? String else { return nil }
            let subPreview = sub["preview"] as? [String: Any]
            let sThumb = (subPreview?["thumbUrl"] as? String).flatMap(URL.init(string:))
            let sSD = (subPreview?["sdUrl"] as? String).flatMap(URL.init(string:))
            return SwitchSubThemeItem(
                id: subId,
                name: subName,
                target: sub["target"] as? String ?? "",
                thumbnailURL: sThumb ?? sSD,
                previewURL: sSD ?? sThumb,
                downloadURL: (sub["downloadUrl"] as? String).flatMap(URL.init(string:))
            )
        }

        let fallbackThumb = thumb ?? subThemes.first?.thumbnailURL
        let fallbackSD = sd ?? subThemes.first?.previewURL

        return SwitchThemeItem(
            id: hexId,
            name: name,
            author: creator,
            description: node["description"] as? String ?? "",
            downloadCount: node["downloadCount"] as? Int ?? 0,
            saveCount: node["saveCount"] as? Int ?? 0,
            isPack: true,
            target: nil,
            thumbnailURL: fallbackThumb,
            previewURL: fallbackSD,
            downloadURL: (node["downloadUrl"] as? String).flatMap(URL.init(string:)),
            pageURL: (node["pageUrl"] as? String).flatMap(URL.init(string:)),
            subThemes: subThemes
        )
    }

    private func executeGraphQL(query: String, variables: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: Self.themezerEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("SwitchUpdater-macOS", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let payload: [String: Any] = [
            "query": query,
            "variables": variables
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SwitchUpdaterError.networkError("Themezer 无 HTTP 响应")
        }

        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        if let errors = json?["errors"] as? [[String: Any]], let msg = errors.first?["message"] as? String {
            throw SwitchUpdaterError.networkError("Themezer 错误（HTTP \(http.statusCode)）：\(msg)")
        }

        guard (200...299).contains(http.statusCode), let json else {
            throw SwitchUpdaterError.networkError("Themezer 请求失败（HTTP \(http.statusCode)）")
        }
        return json
    }

    private func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "SwitchTheme" : cleaned
    }
}
