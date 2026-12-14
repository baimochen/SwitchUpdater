import Foundation

public struct SDVolumeInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let filesystem: String
    public let totalCapacityBytes: Int64
    public let availableCapacityBytes: Int64
    public let isRemovable: Bool
    public let isExternal: Bool
    public let isCustomFolder: Bool
    public let hasEmuMMC: Bool
    public let hasNintendo: Bool
    public let hasAtmosphere: Bool
    public let hasBootloader: Bool
    public let hasPayloadBin: Bool

    public var isLikelySwitchSD: Bool {
        hasEmuMMC || hasNintendo || hasAtmosphere || hasBootloader || hasPayloadBin
    }

    public var hasSwitchVolumeNameConflict: Bool {
        name.caseInsensitiveCompare("SWITCH") == .orderedSame
    }

    public var usedCapacityBytes: Int64 {
        max(0, totalCapacityBytes - availableCapacityBytes)
    }

    public var usedRatio: Double {
        guard totalCapacityBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedCapacityBytes) / Double(totalCapacityBytes)))
    }

    public var isSupportedSwitchFilesystem: Bool {
        let lower = filesystem.lowercased()
        return lower.contains("fat") || lower.contains("ms-dos") || lower.contains("exfat")
    }

    public init(
        id: String,
        name: String,
        url: URL,
        filesystem: String,
        totalCapacityBytes: Int64,
        availableCapacityBytes: Int64,
        isRemovable: Bool,
        isExternal: Bool,
        isCustomFolder: Bool = false,
        hasEmuMMC: Bool,
        hasNintendo: Bool,
        hasAtmosphere: Bool,
        hasBootloader: Bool,
        hasPayloadBin: Bool
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.filesystem = filesystem
        self.totalCapacityBytes = totalCapacityBytes
        self.availableCapacityBytes = availableCapacityBytes
        self.isRemovable = isRemovable
        self.isExternal = isExternal
        self.isCustomFolder = isCustomFolder
        self.hasEmuMMC = hasEmuMMC
        self.hasNintendo = hasNintendo
        self.hasAtmosphere = hasAtmosphere
        self.hasBootloader = hasBootloader
        self.hasPayloadBin = hasPayloadBin
    }
}

public struct PreserveItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isDirectory: Bool
    public let isCoreProtected: Bool
    public var isSelected: Bool
    public let note: String?

    public init(
        name: String,
        isDirectory: Bool,
        isCoreProtected: Bool,
        isSelected: Bool,
        note: String? = nil
    ) {
        self.id = name.lowercased()
        self.name = name
        self.isDirectory = isDirectory
        self.isCoreProtected = isCoreProtected
        self.isSelected = isSelected
        self.note = note
    }
}

public enum UpdateSourceMode: String, CaseIterable, Identifiable, Sendable {
    case onlinePack = "online"
    case localPackage = "local"
    case githubOfficial = "github"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .onlinePack:
            return "在线整合包"
        case .localPackage:
            return "本地整合包"
        case .githubOfficial:
            return "官方纯净三件套"
        }
    }
}

public struct GitHubAssetInfo: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let downloadURL: URL
    public let size: Int64

    public init(id: Int, name: String, downloadURL: URL, size: Int64) {
        self.id = id
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
    }
}

public struct GitHubReleaseInfo: Identifiable, Hashable, Sendable {
    public let id: Int
    public let tagName: String
    public let name: String
    public let isPreRelease: Bool
    public let publishedAt: String
    public let htmlURL: URL
    public let assets: [GitHubAssetInfo]

    public init(
        id: Int,
        tagName: String,
        name: String,
        isPreRelease: Bool,
        publishedAt: String,
        htmlURL: URL,
        assets: [GitHubAssetInfo]
    ) {
        self.id = id
        self.tagName = tagName
        self.name = name
        self.isPreRelease = isPreRelease
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.assets = assets
    }
}

public struct OfficialBundleSelection: Sendable {
    public let atmosphereRelease: GitHubReleaseInfo
    public let hekateRelease: GitHubReleaseInfo
    public let copyHekateAsPayloadBin: Bool
    public let mirrorPrefix: String

    public init(
        atmosphereRelease: GitHubReleaseInfo,
        hekateRelease: GitHubReleaseInfo,
        copyHekateAsPayloadBin: Bool = true,
        mirrorPrefix: String = ""
    ) {
        self.atmosphereRelease = atmosphereRelease
        self.hekateRelease = hekateRelease
        self.copyHekateAsPayloadBin = copyHekateAsPayloadBin
        self.mirrorPrefix = mirrorPrefix
    }
}

public struct DeploymentOptions: Sendable {
    public let preserveTopLevelNames: Set<String>
    public let preserveHekateIPLConfig: Bool
    public let preserveAtmosphereHosts: Bool
    public let cleanJunkAfterDeploy: Bool
    public let stripExtendedAttributes: Bool

    public init(
        preserveTopLevelNames: Set<String>,
        preserveHekateIPLConfig: Bool = true,
        preserveAtmosphereHosts: Bool = true,
        cleanJunkAfterDeploy: Bool = true,
        stripExtendedAttributes: Bool = true
    ) {
        self.preserveTopLevelNames = preserveTopLevelNames
        self.preserveHekateIPLConfig = preserveHekateIPLConfig
        self.preserveAtmosphereHosts = preserveAtmosphereHosts
        self.cleanJunkAfterDeploy = cleanJunkAfterDeploy
        self.stripExtendedAttributes = stripExtendedAttributes
    }
}

public struct UpdatePlan: Sendable {
    public let targetVolume: SDVolumeInfo
    public let stagedRootURL: URL
    public let itemsToPreserve: [String]
    public let itemsToDelete: [String]
    public let itemsToInstall: [String]
    public let preservedSubConfigs: [String]

    public init(
        targetVolume: SDVolumeInfo,
        stagedRootURL: URL,
        itemsToPreserve: [String],
        itemsToDelete: [String],
        itemsToInstall: [String],
        preservedSubConfigs: [String]
    ) {
        self.targetVolume = targetVolume
        self.stagedRootURL = stagedRootURL
        self.itemsToPreserve = itemsToPreserve
        self.itemsToDelete = itemsToDelete
        self.itemsToInstall = itemsToInstall
        self.preservedSubConfigs = preservedSubConfigs
    }
}

public struct CleanSummary: Sendable {
    public let removedDotUnderscoreCount: Int
    public let removedDSStoreCount: Int
    public let removedSystemTrashCount: Int
    public let xattrCleared: Bool
    public let dotCleanRan: Bool

    public var totalRemoved: Int {
        removedDotUnderscoreCount + removedDSStoreCount + removedSystemTrashCount
    }

    public init(
        removedDotUnderscoreCount: Int,
        removedDSStoreCount: Int,
        removedSystemTrashCount: Int,
        xattrCleared: Bool,
        dotCleanRan: Bool
    ) {
        self.removedDotUnderscoreCount = removedDotUnderscoreCount
        self.removedDSStoreCount = removedDSStoreCount
        self.removedSystemTrashCount = removedSystemTrashCount
        self.xattrCleared = xattrCleared
        self.dotCleanRan = dotCleanRan
    }
}

public struct LogEntry: Identifiable, Hashable, Sendable {
    public enum Level: String, Sendable {
        case info
        case success
        case warning
        case error
    }

    public let id: UUID
    public let timestamp: Date
    public let level: Level
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: Level, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public enum SwitchUpdaterError: LocalizedError, Sendable {
    case unsafeTargetPath(String)
    case missingSource(String)
    case unsupportedArchive(String)
    case invalidCFWPackage(String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case networkError(String)
    case assetNotFound(String)
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .unsafeTargetPath(let path):
            return "安全拦截：不允许对系统目录或受保护路径（\(path)）执行清理/写入操作。"
        case .missingSource(let detail):
            return "找不到更新源：\(detail)"
        case .unsupportedArchive(let detail):
            return "不支持的压缩格式：\(detail)"
        case .invalidCFWPackage(let detail):
            return "更新包结构无效：\(detail)"
        case .commandFailed(let command, let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return "执行命令失败（\(command)，退出码 \(exitCode)）：\(trimmed.isEmpty ? "无详细输出" : trimmed)"
        case .networkError(let detail):
            return "网络请求失败：\(detail)"
        case .assetNotFound(let detail):
            return "未找到匹配的发布文件：\(detail)"
        case .ioError(let detail):
            return "文件操作失败：\(detail)"
        }
    }
}
