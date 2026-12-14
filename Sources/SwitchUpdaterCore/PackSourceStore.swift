import Foundation

public enum PackSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case githubRelease = "githubRelease"
    case directArchiveURL = "directArchiveURL"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .githubRelease:
            return "GitHub Releases 仓库"
        case .directArchiveURL:
            return "直接下载链接 (.zip / .7z)"
        }
    }
}

public struct PackSourceDefinition: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var languageTag: String
    public var kind: PackSourceKind
    public var owner: String?
    public var repo: String?
    public var assetKeyword: String?
    public var directURL: String?
    public var homepageURL: String?
    public var includePreReleases: Bool
    public var isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        description: String,
        languageTag: String,
        kind: PackSourceKind,
        owner: String? = nil,
        repo: String? = nil,
        assetKeyword: String? = nil,
        directURL: String? = nil,
        homepageURL: String? = nil,
        includePreReleases: Bool = true,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.languageTag = languageTag
        self.kind = kind
        self.owner = owner
        self.repo = repo
        self.assetKeyword = assetKeyword
        self.directURL = directURL
        self.homepageURL = homepageURL
        self.includePreReleases = includePreReleases
        self.isBuiltIn = isBuiltIn
    }
}

public struct PackSourceStore: Sendable {
    public static let builtInSources: [PackSourceDefinition] = [
        PackSourceDefinition(
            id: "xlcj-nswiki-pack",
            name: "Hahappify 整合包（nswiki 国内直链）",
            description: "B站 UP 主 Hahappify 维护的中文整合包（nswiki.cn 国内高速直链，含中文插件与常用工具，.zip）",
            languageTag: "中文",
            kind: .directArchiveURL,
            directURL: "https://download.nswiki.cn/hahappify/xlcj/atmosphere.zip",
            homepageURL: "https://docs.qq.com/doc/DVW9PVE5sU0FEd0tP",
            includePreReleases: false,
            isBuiltIn: true
        ),
        PackSourceDefinition(
            id: "rumla3434-atmosphere-stable",
            name: "Atmosphere-Stable（中文稳定版）",
            description: "国内维护的稳定版大气层整合包，内置中文 Hekate、DBI、Tesla 与常用插件（.7z）",
            languageTag: "中文",
            kind: .githubRelease,
            owner: "rumla3434",
            repo: "Atmosphere-Stable",
            assetKeyword: ".7z",
            homepageURL: "https://github.com/rumla3434/Atmosphere-Stable",
            includePreReleases: true,
            isBuiltIn: true
        ),
        PackSourceDefinition(
            id: "zghenhen-atmosphere-aio",
            name: "Atmosphere-AIO（中文全功能包）",
            description: "整合汉化 Hekate、DBI 汉化版、Sphaira 与 Tesla 快捷菜单等工具（.7z）",
            languageTag: "中文",
            kind: .githubRelease,
            owner: "zghenhen",
            repo: "Atmosphere-AIO",
            assetKeyword: ".7z",
            homepageURL: "https://github.com/zghenhen/Atmosphere-AIO",
            includePreReleases: true,
            isBuiltIn: true
        ),
        PackSourceDefinition(
            id: "huangqian8-switchscript",
            name: "SwitchScript（中文自动整合包）",
            description: "经典中文自动整合包，提供 ldn_mitm 与 roomcircuit 两种常用分支（.zip）",
            languageTag: "中文",
            kind: .githubRelease,
            owner: "huangqian8",
            repo: "SwitchScript",
            assetKeyword: ".zip",
            homepageURL: "https://github.com/huangqian8/SwitchScript",
            includePreReleases: true,
            isBuiltIn: true
        ),
        PackSourceDefinition(
            id: "sskyns-roastduck-cfwpack",
            name: "RoastDuck 烤鸭整合包（纯净整合）",
            description: "紧跟官方版本的中文纯净兼容整合包，精简稳定（.zip）",
            languageTag: "中文",
            kind: .githubRelease,
            owner: "sskyNS",
            repo: "RoastDuck-CFWPack",
            assetKeyword: ".zip",
            homepageURL: "https://github.com/sskyNS/RoastDuck-CFWPack",
            includePreReleases: true,
            isBuiltIn: true
        ),
        PackSourceDefinition(
            id: "sthetix-hats",
            name: "HATS（国际全套整合包）",
            description: "Sthetix 维护的知名全套包：Hekate + Atmosphere + Tinfoil + 签名补丁（.zip）",
            languageTag: "英文/通用",
            kind: .githubRelease,
            owner: "sthetix",
            repo: "HATS",
            assetKeyword: ".zip",
            homepageURL: "https://github.com/sthetix/HATS",
            includePreReleases: true,
            isBuiltIn: true
        )
    ]

    public let configDirectoryURL: URL
    public let configFileURL: URL
    public let guideFileURL: URL

    public init(configDirectoryURL: URL? = nil) {
        if let configDirectoryURL {
            self.configDirectoryURL = configDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.configDirectoryURL = appSupport.appendingPathComponent("SwitchUpdater", isDirectory: true)
        }
        self.configFileURL = self.configDirectoryURL.appendingPathComponent("sources.json")
        self.guideFileURL = self.configDirectoryURL.appendingPathComponent("如何新增整合包来源.md")
    }

    public func loadSources() throws -> [PackSourceDefinition] {
        let fm = FileManager.default
        try ensureDirectoryAndGuideExist()

        if !fm.fileExists(atPath: configFileURL.path) {
            try saveSources(Self.builtInSources)
            return Self.builtInSources
        }

        let data = try Data(contentsOf: configFileURL)
        let decoded = try JSONDecoder().decode([PackSourceDefinition].self, from: data)
        if decoded.isEmpty {
            try saveSources(Self.builtInSources)
            return Self.builtInSources
        }
        return decoded
    }

    public func saveSources(_ sources: [PackSourceDefinition]) throws {
        try ensureDirectoryAndGuideExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sources)
        try data.write(to: configFileURL, options: .atomic)
    }

    public func restoreBuiltInDefaults(mergingWith existing: [PackSourceDefinition]) throws -> [PackSourceDefinition] {
        var result = existing
        let builtInByID = Dictionary(uniqueKeysWithValues: Self.builtInSources.map { ($0.id, $0) })

        // Refresh built-in metadata (e.g. updated pack names/descriptions) while keeping custom sources
        for idx in result.indices {
            if result[idx].isBuiltIn, let latestBuiltIn = builtInByID[result[idx].id] {
                result[idx] = latestBuiltIn
            }
        }

        let existingIDs = Set(result.map(\.id))
        for builtIn in Self.builtInSources where !existingIDs.contains(builtIn.id) {
            result.append(builtIn)
        }

        // Always pin Hahappify pack to the very top
        if let pinnedIdx = result.firstIndex(where: { $0.id == "xlcj-nswiki-pack" }), pinnedIdx != 0 {
            let pinned = result.remove(at: pinnedIdx)
            result.insert(pinned, at: 0)
        }

        try saveSources(result)
        return result
    }

    public func ensureDirectoryAndGuideExist() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: configDirectoryURL.path) {
            try fm.createDirectory(at: configDirectoryURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: guideFileURL.path) {
            try Self.guideMarkdown(configPath: configFileURL.path).write(
                to: guideFileURL,
                atomically: true,
                encoding: .utf8
            )
        }
    }

    public static func guideMarkdown(configPath: String) -> String {
        """
        # 如何自行新增大气层整合包来源

        你可以通过两种方式新增自己的整合包来源：

        ## 方式一：直接在 App 界面中添加（推荐）
        1. 切换到 **「在线整合包」** 模式。
        2. 点击右上角的 **「+ 新增来源」**。
        3. 选择类型：
           - **GitHub Releases 仓库**：填写仓库所有者（`owner`）和仓库名（`repo`），例如 `https://github.com/foo/bar` 对应 `owner = foo`、`repo = bar`。
           - **直接下载链接**：填写任何直链 `.zip` 或 `.7z` 地址（如私有网盘直链、自建镜像等）。
        4. 保存后即可直接在列表中使用。

        ## 方式二：直接编辑配置文件 `sources.json`
        配置文件路径：`\(configPath)`

        ### 字段说明
        - `id`: 唯一标识符（英文/数字/短横线，不可重复）
        - `name`: 界面上显示的整合包名称
        - `description`: 简要说明
        - `languageTag`: 语言标签，例如 `"中文"` 或 `"英文"`
        - `kind`:
          - `"githubRelease"`：从 GitHub Releases 自动获取最新版本并下载
          - `"directArchiveURL"`：从 `directURL` 指定的直链直接下载
        - `owner` / `repo`: GitHub 仓库的作者与仓库名（仅 `githubRelease` 需要）
        - `assetKeyword`: 附件文件名过滤关键字（可选，例如 `".zip"`、`".7z"` 或 `"ldn_mitm"`；留空则自动匹配 `.zip` / `.7z`）
        - `directURL`: 压缩包直链（仅 `directArchiveURL` 需要）
        - `homepageURL`: 主页/发布页链接（可选）
        - `includePreReleases`: 是否包含预发布版本（`true` / `false`）
        - `isBuiltIn`: 是否内置来源（自定义填 `false`）

        ### 示例：新增一个 GitHub 整合包
        ```json
        {
          "assetKeyword": ".zip",
          "description": "我常用的自定义整合包",
          "homepageURL": "https://github.com/yourname/your-pack",
          "id": "my-custom-pack",
          "includePreReleases": true,
          "isBuiltIn": false,
          "kind": "githubRelease",
          "languageTag": "中文",
          "name": "我的专属整合包",
          "owner": "yourname",
          "repo": "your-pack"
        }
        ```
        """
    }
}
