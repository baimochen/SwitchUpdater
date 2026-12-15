import AppKit
import Foundation
import SwitchUpdaterCore

enum SidebarTab: String, CaseIterable, Identifiable {
    case update = "大气层更新"
    case mtp = "DBI / MTP 文件管理"
    case themes = "主题中心"
    case cleaner = "诊断、备份与清理"
    case mcp = "MCP 服务"
    case logs = "操作日志"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .update: return "arrow.triangle.2.circlepath.circle"
        case .mtp: return "cable.connector"
        case .themes: return "paintpalette"
        case .cleaner: return "stethoscope"
        case .mcp: return "point.3.connected.trianglepath.dotted"
        case .logs: return "doc.text.magnifyingglass"
        }
    }
}

private final class TempStageCleanup {
    var url: URL?
    deinit {
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedTab: SidebarTab = .update
    @Published var volumes: [SDVolumeInfo] = []
    @Published var selectedVolumeID: String?
    @Published var preserveItems: [PreserveItem] = []

    @Published var sourceMode: UpdateSourceMode = .onlinePack {
        didSet {
            if sourceMode == .githubOfficial {
                preserveHekateIPLConfig = true
                preserveAtmosphereHosts = true
            } else {
                preserveHekateIPLConfig = false
                preserveAtmosphereHosts = false
            }
        }
    }

    // Online pack source state
    @Published var packSources: [PackSourceDefinition] = []
    @Published var selectedPackSourceID: String?
    @Published var selectedPackRelease: GitHubReleaseInfo?
    @Published var matchedPackAssets: [GitHubAssetInfo] = []
    @Published var selectedAssetID: Int?
    @Published var isFetchingPackRelease = false
    @Published var showAddSourceSheet = false
    @Published var showSourceGuideSheet = false

    // Local source state
    @Published var localSourceURL: URL?
    @Published var stagedLocalURL: URL?
    @Published var stagedPreviewItems: [String] = []
    @Published var isPreparingLocalPackage = false
    @Published var isDropTargeted = false

    // GitHub official source state
    @Published var includePreReleases = true
    @Published var atmosphereRelease: GitHubReleaseInfo?
    @Published var hekateRelease: GitHubReleaseInfo?
    @Published var copyHekateAsPayloadBin = true
    @Published var githubMirrorPrefix = ""
    @Published var isFetchingReleases = false

    // Options
    @Published var createSnapshotBeforeUpdate = true
    @Published var preserveHekateIPLConfig = false
    @Published var preserveAtmosphereHosts = false
    @Published var cleanJunkAfterDeploy = true
    @Published var stripExtendedAttributes = true
    @Published var autoEjectAfterDeploy = false

    // Execution state
    @Published var isBusy = false
    @Published var progressValue: Double = 0
    @Published var statusText = "就绪"
    @Published var pendingPlan: UpdatePlan?
    @Published var showPlanSheet = false
    @Published var lastSuccessMessage: String?
    @Published var errorMessage: String?
    @Published var logs: [LogEntry] = []

    // Snapshots & Crash Report Diagnostics
    @Published var snapshots: [SnapshotInfo] = []
    @Published var pendingRestoreSnapshot: SnapshotInfo?
    @Published var showRestoreSnapshotConfirm = false
    @Published var crashReports: [CrashReportItem] = []
    @Published var erptReportCount = 0
    @Published var isScanningCrashes = false
    @Published var selectedCrashReportForDetail: CrashReportItem?

    // Theme Center
    @Published var themeSources: [ThemeSourceDefinition] = []
    @Published var selectedThemeSourceID: String?
    @Published var themeTargetFilter: SwitchThemeTargetFilter = .all
    @Published var themeSearchQuery = ""
    @Published var themePage = 1
    @Published var themeItems: [SwitchThemeItem] = []
    @Published var isLoadingThemes = false
    @Published var isInstallingTheme = false
    @Published var selectedThemeForPreview: SwitchThemeItem?
    @Published var showAddThemeSourceSheet = false
    @Published var themeStatusBanner: String?
    @Published var themeDropTargeted = false

    // MCP Status
    @Published var mcpVerificationOutput: String?
    @Published var isVerifyingMCP = false

    // MTP / DBI Finder-style state
    @Published var usbConflicts: [USBConflictProcess] = []
    @Published var mtpDevice: MtpDeviceSummary?
    @Published var mtpStorages: [MtpStorageItem] = []
    @Published var selectedMtpStorageID: UInt32?
    @Published var mtpCurrentPath: String = "/"
    @Published var mtpEntries: [MtpFileEntry] = []
    @Published var selectedMtpEntryIDs: Set<String> = []
    @Published var mtpSearchQuery: String = ""
    @Published var mtpSortOrder: [KeyPathComparator<MtpFileEntry>] = [
        KeyPathComparator(\MtpFileEntry.name, order: .forward)
    ]
    @Published var mtpQueue: [MtpTransferTaskItem] = []
    @Published var mtpActiveProgress: MtpTransferProgress?
    @Published var isMtpConnecting = false
    @Published var isMtpListing = false
    @Published var isMtpTransferring = false
    @Published var mtpDropTargeted = false
    @Published var mtpStatusMessage = "请先在 Switch 上打开 DBI → Run MTP responder，并用数据线直连 Mac。"
    @Published var showNewMtpFolderSheet = false
    @Published var renameTargetEntry: MtpFileEntry?
    @Published var pendingDeleteEntries: [MtpFileEntry] = []
    @Published var showDeleteMtpConfirmAlert = false

    private let sdService = SDCardService()
    private let prepService = PackagePreparationService()
    private let githubService = GitHubReleaseService()
    private let deployService = DeploymentService()
    private let sourceStore = PackSourceStore()
    private let snapshotService = SnapshotService()
    private let crashService = CrashReportService()
    private let themeStore = ThemeSourceStore()
    private let themeService = ThemeService()
    private let mtpService = MtpService()
    private let stageCleanup = TempStageCleanup()
    private var mtpQueueTask: Task<Void, Never>?

    var selectedVolume: SDVolumeInfo? {
        volumes.first(where: { $0.id == selectedVolumeID })
    }

    var selectedPackSource: PackSourceDefinition? {
        packSources.first(where: { $0.id == selectedPackSourceID })
    }

    var selectedPackAsset: GitHubAssetInfo? {
        matchedPackAssets.first(where: { $0.id == selectedAssetID }) ?? matchedPackAssets.first
    }

    var selectedThemeSource: ThemeSourceDefinition? {
        themeSources.first(where: { $0.id == selectedThemeSourceID })
    }

    var selectedMtpStorage: MtpStorageItem? {
        mtpStorages.first(where: { $0.id == selectedMtpStorageID })
    }

    var filteredSortedMtpEntries: [MtpFileEntry] {
        let query = mtpSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [MtpFileEntry]
        if query.isEmpty {
            filtered = mtpEntries
        } else {
            filtered = mtpEntries.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return filtered.sorted { lhs, rhs in
            if lhs.isDir != rhs.isDir {
                return lhs.isDir && !rhs.isDir
            }
            for comparator in mtpSortOrder {
                let result = comparator.compare(lhs, rhs)
                if result != .orderedSame {
                    return result == .orderedAscending
                }
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    var selectedMtpEntries: [MtpFileEntry] {
        mtpEntries.filter { selectedMtpEntryIDs.contains($0.id) }
    }

    var selectedMtpTotalBytes: Int64 {
        selectedMtpEntries.filter { !$0.isDir }.reduce(0) { $0 + max(0, $1.size) }
    }

    var mtpBreadcrumbs: [(title: String, path: String)] {
        var crumbs: [(String, String)] = [(selectedMtpStorage?.displayName ?? "根目录", "/")]
        let parts = mtpCurrentPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .map(String.init)
        var running = ""
        for part in parts {
            running += "/\(part)"
            crumbs.append((part, running))
        }
        return crumbs
    }

    var sourcesConfigPath: String {
        sourceStore.configFileURL.path
    }

    var sourcesGuideText: String {
        PackSourceStore.guideMarkdown(configPath: sourceStore.configFileURL.path)
    }

    var themeSourcesConfigPath: String {
        themeStore.configFileURL.path
    }

    var mcpExecutablePath: String {
        if let bundleExecDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let bundled = bundleExecDir.appendingPathComponent("switch-helper-mcp")
            if FileManager.default.isExecutableFile(atPath: bundled.path) {
                return bundled.path
            }
        }
        return "/Applications/Switch 助手.app/Contents/MacOS/switch-helper-mcp"
    }

    var mcpServerExists: Bool {
        FileManager.default.isExecutableFile(atPath: mcpExecutablePath)
    }

    var mcpConfigSnippetJSON: String {
        """
        {
          "mcpServers": {
            "switch-helper": {
              "command": "\(mcpExecutablePath)",
              "args": []
            }
          }
        }
        """
    }

    var hasLocalNXThemesInstallerInDownloads: Bool {
        let p = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/NXThemesInstaller.nro").path
        return FileManager.default.fileExists(atPath: p)
    }

    var canPreparePlan: Bool {
        guard selectedVolume != nil, !isBusy else { return false }
        switch sourceMode {
        case .onlinePack:
            guard let source = selectedPackSource else { return false }
            switch source.kind {
            case .githubRelease:
                return selectedPackAsset != nil && !isFetchingPackRelease
            case .directArchiveURL:
                guard let urlStr = source.directURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                      URL(string: urlStr) != nil else { return false }
                return true
            }
        case .localPackage:
            return stagedLocalURL != nil && !isPreparingLocalPackage
        case .githubOfficial:
            return atmosphereRelease != nil && hekateRelease != nil && !isFetchingReleases
        }
    }

    init() {
        loadPackSources()
        loadThemeSources()
        reloadSnapshots()
        appendLog(.info, "Switch 助手已启动，点击「刷新磁盘」即可检测连接的 Switch SD 卡。")
        Task {
            await refreshVolumes(logIfEmpty: true)
            await scanUSBConflicts()
        }
    }

    deinit {
        mtpQueueTask?.cancel()
        let service = mtpService
        Task.detached {
            await service.shutdown()
        }
    }

    // MARK: - Pack Sources

    func loadPackSources() {
        do {
            let loaded = try sourceStore.loadSources()
            let merged = try sourceStore.restoreBuiltInDefaults(mergingWith: loaded)
            packSources = merged
            if let current = selectedPackSourceID, merged.contains(where: { $0.id == current }) {
                return
            }
            selectedPackSourceID = merged.first?.id
        } catch {
            packSources = PackSourceStore.builtInSources
            selectedPackSourceID = packSources.first?.id
            appendLog(.warning, "读取 sources.json 失败，已回退内置源：\(error.localizedDescription)")
        }
    }

    func selectPackSource(id: String?) {
        selectedPackSourceID = id
        selectedPackRelease = nil
        matchedPackAssets = []
        selectedAssetID = nil
        lastSuccessMessage = nil
    }

    func fetchSelectedPackRelease() async {
        guard let source = selectedPackSource else { return }
        guard source.kind == .githubRelease else { return }
        guard let owner = source.owner, let repo = source.repo else {
            presentError(SwitchUpdaterError.missingSource("该来源缺少 GitHub owner/repo 配置"))
            return
        }

        isFetchingPackRelease = true
        lastSuccessMessage = nil
        appendLog(.info, "正在检查整合包更新：\(source.name)（\(owner)/\(repo)）...")

        do {
            let release = try await githubService.fetchLatestRelease(
                owner: owner,
                repo: repo,
                includePreReleases: source.includePreReleases
            )
            let assets = githubService.matchingArchiveAssets(in: release, keyword: source.assetKeyword)
            guard !assets.isEmpty else {
                throw SwitchUpdaterError.assetNotFound("版本 \(release.tagName) 中未找到 .zip / .7z / .rar 附件")
            }
            selectedPackRelease = release
            matchedPackAssets = assets
            selectedAssetID = assets.first?.id
            isFetchingPackRelease = false
            appendLog(.success, "获取到 \(source.name) 最新版：\(release.tagName)（\(assets.count) 个压缩包可选）")
        } catch {
            isFetchingPackRelease = false
            presentError(error)
        }
    }

    func addCustomPackSource(_ newSource: PackSourceDefinition) {
        var updated = packSources
        if let idx = updated.firstIndex(where: { $0.id == newSource.id }) {
            updated[idx] = newSource
        } else {
            updated.append(newSource)
        }
        do {
            try sourceStore.saveSources(updated)
            packSources = updated
            selectPackSource(id: newSource.id)
            appendLog(.success, "已保存自定义整合包来源：\(newSource.name)")
        } catch {
            presentError(error)
        }
    }

    func deletePackSource(id: String) {
        let updated = packSources.filter { $0.id != id }
        do {
            try sourceStore.saveSources(updated)
            packSources = updated
            if selectedPackSourceID == id {
                selectPackSource(id: updated.first?.id)
            }
            appendLog(.info, "已移除来源：\(id)")
        } catch {
            presentError(error)
        }
    }

    func restoreBuiltInSources() {
        do {
            let merged = try sourceStore.restoreBuiltInDefaults(mergingWith: packSources)
            packSources = merged
            if selectedPackSourceID == nil {
                selectPackSource(id: merged.first?.id)
            }
            appendLog(.success, "已恢复并补充内置中文/热门整合包来源。")
        } catch {
            presentError(error)
        }
    }

    func openSourcesConfigInFinder() {
        do {
            try sourceStore.ensureDirectoryAndGuideExist()
            if !FileManager.default.fileExists(atPath: sourceStore.configFileURL.path) {
                try sourceStore.saveSources(packSources)
            }
            NSWorkspace.shared.activateFileViewerSelecting([sourceStore.configFileURL])
        } catch {
            presentError(error)
        }
    }

    func reloadSourcesFromDisk() {
        loadPackSources()
        selectedPackRelease = nil
        matchedPackAssets = []
        selectedAssetID = nil
        appendLog(.info, "已从 sources.json 重新加载 \(packSources.count) 个整合包来源。")
    }

    // MARK: - SD Card & Update

    func refreshVolumes(logIfEmpty: Bool = false) async {
        let scanned = await sdService.scanMountedVolumes()
        let customVolumes = volumes.filter(\.isCustomFolder)
        var merged = scanned
        for custom in customVolumes where !merged.contains(where: { $0.id == custom.id }) {
            merged.append(custom)
        }
        volumes = merged

        if let current = selectedVolumeID, merged.contains(where: { $0.id == current }) {
            await reloadPreserveItems()
        } else if let firstSwitch = merged.first(where: \.isLikelySwitchSD) ?? merged.first {
            selectedVolumeID = firstSwitch.id
            await reloadPreserveItems()
        } else {
            selectedVolumeID = nil
            preserveItems = []
        }

        if !scanned.isEmpty || logIfEmpty {
            appendLog(.info, "检测磁盘完成：发现 \(scanned.count) 个外置/FAT卷。")
        }
    }

    func selectVolume(id: String?) {
        selectedVolumeID = id
        lastSuccessMessage = nil
        Task {
            await reloadPreserveItems()
            if selectedTab == .cleaner {
                await scanCrashReports()
            }
        }
    }

    func reloadPreserveItems() async {
        guard let volume = selectedVolume else {
            preserveItems = []
            return
        }
        do {
            preserveItems = try sdService.scanPreserveItems(at: volume.url)
        } catch {
            preserveItems = []
            appendLog(.warning, "读取 SD 卡目录失败：\(error.localizedDescription)")
        }
    }

    func chooseCustomSDDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择 Switch SD 卡或目标文件夹"
        panel.message = "请选择已挂载的 Switch TF 卡根目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try sdService.validateSafeTarget(url)
                let info = await sdService.inspectCustomFolder(at: url)
                if let idx = volumes.firstIndex(where: { $0.id == info.id }) {
                    volumes[idx] = info
                } else {
                    volumes.append(info)
                }
                selectedVolumeID = info.id
                await reloadPreserveItems()
                appendLog(.info, "已选择目标目录：\(url.path)")
            } catch {
                presentError(error)
            }
        }
    }

    func chooseLocalPackage() {
        let panel = NSOpenPanel()
        panel.title = "选择大气层整合包（.zip / .7z / .rar 或已解压目录）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadLocalPackage(from: url)
    }

    func loadLocalPackage(from url: URL) {
        if let old = stagedLocalURL {
            try? FileManager.default.removeItem(at: old)
            stagedLocalURL = nil
            stageCleanup.url = nil
        }
        localSourceURL = url
        stagedPreviewItems = []
        isPreparingLocalPackage = true
        lastSuccessMessage = nil
        appendLog(.info, "正在解析更新包：\(url.lastPathComponent)")

        Task {
            do {
                let staged = try await prepService.prepareLocalPackage(from: url)
                let items = try FileManager.default.contentsOfDirectory(atPath: staged.path)
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                stagedLocalURL = staged
                stageCleanup.url = staged
                stagedPreviewItems = items
                isPreparingLocalPackage = false
                appendLog(.success, "更新包校验通过，识别到 \(items.count) 个根目录项：\(items.joined(separator: ", "))")
            } catch {
                isPreparingLocalPackage = false
                localSourceURL = nil
                presentError(error)
            }
        }
    }

    func fetchOfficialReleases() async {
        isFetchingReleases = true
        lastSuccessMessage = nil
        appendLog(.info, "正在从 GitHub 获取最新 Atmosphère 与 Hekate 版本...")
        do {
            async let atmoTask = githubService.fetchLatestAtmosphere(includePreReleases: includePreReleases)
            async let hekateTask = githubService.fetchLatestHekate(includePreReleases: false)
            let (atmo, hekate) = try await (atmoTask, hekateTask)
            atmosphereRelease = atmo
            hekateRelease = hekate
            isFetchingReleases = false
            appendLog(.success, "获取成功：Atmosphère \(atmo.tagName)，Hekate \(hekate.tagName)")
        } catch {
            isFetchingReleases = false
            presentError(error)
        }
    }

    func prepareAndShowUpdatePlan() {
        guard let volume = selectedVolume else { return }
        lastSuccessMessage = nil

        Task {
            isBusy = true
            defer { isBusy = false }

            do {
                let stagedURL: URL
                switch sourceMode {
                case .onlinePack:
                    guard let source = selectedPackSource else {
                        throw SwitchUpdaterError.missingSource("请先选择一个整合包来源")
                    }
                    let downloadURL: URL
                    let fileName: String
                    switch source.kind {
                    case .githubRelease:
                        guard let asset = selectedPackAsset else {
                            throw SwitchUpdaterError.missingSource("请先点击“检查最新版本”获取下载附件")
                        }
                        downloadURL = asset.downloadURL
                        fileName = asset.name
                    case .directArchiveURL:
                        guard let raw = source.directURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                              let url = URL(string: raw) else {
                            throw SwitchUpdaterError.missingSource("直链地址无效")
                        }
                        downloadURL = url
                        fileName = url.lastPathComponent.isEmpty ? "pack.zip" : url.lastPathComponent
                    }
                    progressValue = 0.08
                    statusText = "正在下载并解析 \(source.name)..."
                    stagedURL = try await githubService.prepareCustomPackArchive(
                        from: downloadURL,
                        fileName: fileName,
                        mirrorPrefix: githubMirrorPrefix
                    ) { msg in
                        await MainActor.run {
                            self.statusText = msg
                            self.appendLog(.info, msg)
                        }
                    }

                case .localPackage:
                    guard let existing = stagedLocalURL else {
                        throw SwitchUpdaterError.missingSource("请先选择本地整合包")
                    }
                    stagedURL = existing

                case .githubOfficial:
                    guard let atmo = atmosphereRelease, let hekate = hekateRelease else {
                        throw SwitchUpdaterError.missingSource("请先拉取官方版本信息")
                    }
                    progressValue = 0.05
                    statusText = "正在从 GitHub 下载并合并官方更新包..."
                    let selection = OfficialBundleSelection(
                        atmosphereRelease: atmo,
                        hekateRelease: hekate,
                        copyHekateAsPayloadBin: copyHekateAsPayloadBin,
                        mirrorPrefix: githubMirrorPrefix
                    )
                    stagedURL = try await githubService.prepareOfficialBundle(selection: selection) { msg in
                        await MainActor.run {
                            self.statusText = msg
                            self.appendLog(.info, msg)
                        }
                    }
                }

                let options = currentDeploymentOptions()
                let plan = try deployService.buildUpdatePlan(
                    targetVolume: volume,
                    stagedRootURL: stagedURL,
                    options: options
                )
                pendingPlan = plan
                showPlanSheet = true
                statusText = "等待确认更新计划"
            } catch {
                presentError(error)
            }
        }
    }

    func confirmAndExecutePlan() {
        guard let plan = pendingPlan else { return }
        showPlanSheet = false

        Task {
            isBusy = true
            progressValue = 0.03
            statusText = "准备开始更新..."
            defer {
                isBusy = false
                if sourceMode != .localPackage {
                    try? FileManager.default.removeItem(at: plan.stagedRootURL)
                }
                pendingPlan = nil
            }

            do {
                var snapshotNote = ""
                if createSnapshotBeforeUpdate && !plan.itemsToDelete.isEmpty {
                    statusText = "正在创建旧系统快照（支持一键回滚）..."
                    let snap = try await snapshotService.createSnapshot(
                        from: plan.targetVolume.url,
                        volumeName: plan.targetVolume.name,
                        itemsToBackup: plan.itemsToDelete,
                        note: "更新前自动备份"
                    )
                    reloadSnapshots()
                    snapshotNote = " 已自动备份旧版快照（\(formatBytes(snap.totalBytes))）。"
                    appendLog(.info, "已创建更新前快照：\(snap.id)（\(snap.backedUpItems.joined(separator: "、"))）")
                }

                let options = currentDeploymentOptions()
                let cleanSummary = try await deployService.executeUpdate(
                    plan: plan,
                    options: options
                ) { ratio, message in
                    await MainActor.run {
                        self.progressValue = ratio
                        self.statusText = message
                    }
                }

                var msg = "更新成功！已保留 \(plan.itemsToPreserve.joined(separator: "、"))，写入 \(plan.itemsToInstall.count) 个目录/文件。\(snapshotNote)"
                if let cleanSummary {
                    msg += " 清理了 \(cleanSummary.totalRemoved) 个 Mac 隐藏文件。"
                }
                appendLog(.success, msg)

                if autoEjectAfterDeploy && !plan.targetVolume.isCustomFolder {
                    statusText = "正在安全推出 SD 卡..."
                    try await sdService.ejectVolume(at: plan.targetVolume.url)
                    msg += " SD 卡已安全推出，可以放心拔出。"
                    appendLog(.success, "已安全推出 SD 卡：\(plan.targetVolume.name)")
                    await refreshVolumes()
                } else {
                    await reloadPreserveItems()
                }

                lastSuccessMessage = msg
                statusText = "更新完成"
            } catch {
                presentError(error)
            }
        }
    }

    func cancelPendingPlan() {
        if let plan = pendingPlan, sourceMode != .localPackage {
            try? FileManager.default.removeItem(at: plan.stagedRootURL)
        }
        pendingPlan = nil
        showPlanSheet = false
        statusText = "已取消更新"
        appendLog(.info, "用户取消了本次更新。")
    }

    func runStandaloneCleanup() {
        guard let volume = selectedVolume else { return }
        lastSuccessMessage = nil
        Task {
            isBusy = true
            statusText = "正在扫描并清理 macOS 隐藏文件..."
            progressValue = 0.4
            defer { isBusy = false }

            do {
                let summary = try await deployService.cleanMacJunk(
                    at: volume.url,
                    stripExtendedAttributes: stripExtendedAttributes
                )
                progressValue = 1.0
                statusText = "清理完成"
                let message = "清理完成：删除 ._* 文件 \(summary.removedDotUnderscoreCount) 个、.DS_Store \(summary.removedDSStoreCount) 个、系统垃圾 \(summary.removedSystemTrashCount) 项。"
                lastSuccessMessage = message
                appendLog(.success, message)
            } catch {
                presentError(error)
            }
        }
    }

    func ejectSelectedVolume() {
        guard let volume = selectedVolume else { return }
        Task {
            isBusy = true
            statusText = "正在安全推出 \(volume.name)..."
            defer { isBusy = false }

            do {
                try await sdService.ejectVolume(at: volume.url)
                appendLog(.success, "已安全推出 SD 卡：\(volume.name)")
                lastSuccessMessage = "已安全推出 \(volume.name)，现在可以放心拔出读卡器。"
                statusText = "已安全推出"
                await refreshVolumes()
            } catch {
                presentError(error)
            }
        }
    }

    func togglePreserveItem(id: String, isSelected: Bool) {
        guard let idx = preserveItems.firstIndex(where: { $0.id == id }) else { return }
        if preserveItems[idx].isCoreProtected { return }
        preserveItems[idx].isSelected = isSelected
    }

    // MARK: - Snapshots & Crash Diagnostics

    func reloadSnapshots() {
        do {
            snapshots = try snapshotService.listSnapshots()
        } catch {
            snapshots = []
        }
    }

    func createManualSnapshot() {
        guard let volume = selectedVolume else { return }
        Task {
            isBusy = true
            statusText = "正在创建系统快照..."
            progressValue = 0.4
            defer { isBusy = false }

            do {
                let items = try sdService.scanPreserveItems(at: volume.url)
                    .filter { !$0.isCoreProtected }
                    .map(\.name)
                let snap = try await snapshotService.createSnapshot(
                    from: volume.url,
                    volumeName: volume.name,
                    itemsToBackup: items,
                    note: "手动备份"
                )
                reloadSnapshots()
                progressValue = 1.0
                statusText = "快照创建完成"
                let msg = "已创建快照（\(formatBytes(snap.totalBytes))），包含 \(snap.backedUpItems.count) 项 CFW 目录/文件。"
                lastSuccessMessage = msg
                appendLog(.success, msg)
            } catch {
                presentError(error)
            }
        }
    }

    func requestRestoreSnapshot(_ snapshot: SnapshotInfo) {
        pendingRestoreSnapshot = snapshot
        showRestoreSnapshotConfirm = true
    }

    func confirmRestoreSnapshot() {
        guard let snap = pendingRestoreSnapshot, let volume = selectedVolume else { return }
        pendingRestoreSnapshot = nil
        showRestoreSnapshotConfirm = false

        Task {
            isBusy = true
            statusText = "正在回滚快照..."
            progressValue = 0.1
            defer { isBusy = false }

            do {
                let preserveNames = Set(preserveItems.filter(\.isSelected).map(\.name))
                    .union(["emuMMC", "Nintendo"])
                _ = try await snapshotService.restoreSnapshot(
                    snap,
                    to: volume.url,
                    preserveTopLevelNames: preserveNames
                ) { ratio, msg in
                    await MainActor.run {
                        self.progressValue = ratio
                        self.statusText = msg
                    }
                }
                await reloadPreserveItems()
                let msg = "已成功回滚到快照「\(snap.id)」，emuMMC 与 Nintendo 保持不变。"
                lastSuccessMessage = msg
                statusText = "回滚完成"
                appendLog(.success, msg)
            } catch {
                presentError(error)
            }
        }
    }

    func deleteSnapshot(_ snapshot: SnapshotInfo) {
        do {
            try snapshotService.deleteSnapshot(snapshot)
            reloadSnapshots()
            appendLog(.info, "已删除快照：\(snapshot.id)")
        } catch {
            presentError(error)
        }
    }

    func scanCrashReports() async {
        guard let volume = selectedVolume else {
            crashReports = []
            erptReportCount = 0
            return
        }
        isScanningCrashes = true
        defer { isScanningCrashes = false }

        do {
            let result = try crashService.scanCrashReports(at: volume.url)
            crashReports = result.reports
            erptReportCount = result.erptReportCount
            appendLog(.info, "崩溃诊断扫描完成：发现 \(result.reports.count) 份崩溃报告。")
        } catch {
            presentError(error)
        }
    }

    func disableCrashModule(programID: String) {
        guard let volume = selectedVolume else { return }
        do {
            try crashService.disableModule(programID: programID, at: volume.url)
            appendLog(.success, "已禁用冲突模块 \(programID)")
            Task { await scanCrashReports() }
        } catch {
            presentError(error)
        }
    }

    func removeCrashModule(programID: String) {
        guard let volume = selectedVolume else { return }
        do {
            try crashService.removeModule(programID: programID, at: volume.url)
            appendLog(.success, "已移除崩溃模块目录 /atmosphere/contents/\(programID)")
            Task { await scanCrashReports() }
        } catch {
            presentError(error)
        }
    }

    func clearAllCrashReports() {
        guard let volume = selectedVolume else { return }
        do {
            let count = try crashService.clearAllReports(at: volume.url)
            appendLog(.info, "已清理 \(count) 份崩溃日志。")
            Task { await scanCrashReports() }
        } catch {
            presentError(error)
        }
    }

    // MARK: - Theme Center

    func loadThemeSources() {
        do {
            let loaded = try themeStore.loadSources()
            themeSources = loaded
            if let current = selectedThemeSourceID, loaded.contains(where: { $0.id == current }) {
                return
            }
            selectedThemeSourceID = loaded.first?.id
        } catch {
            themeSources = ThemeSourceStore.builtInSources
            selectedThemeSourceID = themeSources.first?.id
        }
    }

    func selectThemeSource(id: String) {
        selectedThemeSourceID = id
        themePage = 1
        Task {
            await fetchThemes(resetPage: true)
        }
    }

    func fetchThemes(resetPage: Bool = false) async {
        guard let source = selectedThemeSource else { return }
        if resetPage {
            themePage = 1
        }
        isLoadingThemes = true
        themeStatusBanner = nil
        defer { isLoadingThemes = false }

        do {
            let list = try await themeService.fetchThemes(
                source: source,
                query: themeSearchQuery,
                page: themePage,
                limit: 24,
                targetFilter: themeTargetFilter
            )
            themeItems = list
            appendLog(.info, "主题库「\(source.name)」加载完成：共 \(list.count) 项。")
        } catch {
            presentError(error)
        }
    }

    func addCustomThemeSource(_ source: ThemeSourceDefinition) {
        var updated = themeSources
        updated.append(source)
        do {
            try themeStore.saveSources(updated)
            themeSources = updated
            selectThemeSource(id: source.id)
            appendLog(.success, "已添加自定义主题源：\(source.name)")
        } catch {
            presentError(error)
        }
    }

    func deleteCustomThemeSource(id: String) {
        let updated = themeSources.filter { $0.id != id }
        do {
            try themeStore.saveSources(updated)
            themeSources = updated
            if selectedThemeSourceID == id, let first = updated.first {
                selectThemeSource(id: first.id)
            }
        } catch {
            presentError(error)
        }
    }

    func openThemeSourcesConfigInFinder() {
        do {
            if !FileManager.default.fileExists(atPath: themeStore.configFileURL.path) {
                try themeStore.saveSources(themeSources)
            }
            NSWorkspace.shared.activateFileViewerSelecting([themeStore.configFileURL])
        } catch {
            presentError(error)
        }
    }

    func installThemeToSDCard(_ theme: SwitchThemeItem) {
        guard let volume = selectedVolume else {
            presentError(SwitchUpdaterError.missingSource("请先选择或刷新连接 Switch SD 卡"))
            return
        }
        isInstallingTheme = true
        themeStatusBanner = "正在下载并安装主题「\(theme.name)」到 SD 卡..."

        Task {
            defer { isInstallingTheme = false }
            do {
                let dest = try await themeService.installThemeToSDCard(theme, volumeURL: volume.url)
                let msg = "主题已安装到 \(dest.path)（请在 Switch 相册打开 NXThemes Installer 应用主题）。"
                themeStatusBanner = msg
                appendLog(.success, msg)
            } catch {
                themeStatusBanner = nil
                presentError(error)
            }
        }
    }

    func installThemeViaMTP(_ theme: SwitchThemeItem) {
        isInstallingTheme = true
        themeStatusBanner = "正在通过 MTP 将主题「\(theme.name)」部署到 Switch /themes/..."

        Task {
            defer { isInstallingTheme = false }
            do {
                let sdStorage = try await ensureConnectedMtpSDStorage()
                let stagedRoot = try await themeService.downloadAndStageTheme(theme)
                defer { try? FileManager.default.removeItem(at: stagedRoot) }
                let folders = try FileManager.default.contentsOfDirectory(at: stagedRoot, includingPropertiesForKeys: nil)
                try await mtpService.upload(
                    storageId: sdStorage.id,
                    sources: folders.map(\.path),
                    dest: "/themes",
                    isVirtualInstallStorage: false
                ) { _ in }
                let msg = "已通过 MTP 将主题「\(theme.name)」安装至 /themes/ 目录！"
                themeStatusBanner = msg
                appendLog(.success, msg)
            } catch {
                themeStatusBanner = nil
                presentError(error)
            }
        }
    }

    func installNXThemesInstallerToSD() {
        guard let volume = selectedVolume else {
            presentError(SwitchUpdaterError.missingSource("请先在左侧选择或刷新 Switch SD 卡"))
            return
        }
        isInstallingTheme = true
        themeStatusBanner = "正在部署 NXThemesInstaller.nro 到 /switch/..."

        Task {
            defer { isInstallingTheme = false }
            do {
                let mirror = githubMirrorPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "https://ghfast.top/"
                    : githubMirrorPrefix
                let dest = try await themeService.installNXThemesInstallerToSDCard(
                    volumeURL: volume.url,
                    mirrorPrefix: mirror
                )
                let msg = "NXThemesInstaller.nro 已安装到：\(dest.path)"
                themeStatusBanner = msg
                appendLog(.success, msg)
            } catch {
                themeStatusBanner = nil
                presentError(error)
            }
        }
    }

    func installNXThemesInstallerViaMTP() {
        isInstallingTheme = true
        themeStatusBanner = "正在通过 MTP 部署 NXThemesInstaller.nro 到 /switch/..."

        Task {
            defer { isInstallingTheme = false }
            do {
                let sdStorage = try await ensureConnectedMtpSDStorage()
                let mirror = githubMirrorPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "https://ghfast.top/"
                    : githubMirrorPrefix
                let nroURL = try await themeService.resolveOrDownloadNXThemesInstaller(mirrorPrefix: mirror)
                try await mtpService.upload(
                    storageId: sdStorage.id,
                    sources: [nroURL.path],
                    dest: "/switch",
                    isVirtualInstallStorage: false
                ) { _ in }
                let msg = "已通过 MTP 一键部署 NXThemesInstaller.nro 到 Switch /switch/ 目录！"
                themeStatusBanner = msg
                appendLog(.success, msg)
            } catch {
                themeStatusBanner = nil
                presentError(error)
            }
        }
    }

    func chooseAndImportLocalThemes(viaMTP: Bool) {
        let panel = NSOpenPanel()
        panel.title = viaMTP ? "导入本地主题并通过 MTP 上传到 /themes/" : "导入本地主题到 SD 卡 /themes/"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importLocalThemes(urls: panel.urls, viaMTP: viaMTP)
    }

    func importLocalThemes(urls: [URL], viaMTP: Bool) {
        let cleanURLs = urls.filter { !MtpService.isMacJunkPath($0) }
        guard !cleanURLs.isEmpty else { return }

        if !viaMTP, selectedVolume == nil {
            presentError(SwitchUpdaterError.missingSource("未检测到 SD 卡；请先插卡刷新，或使用「导入主题 → MTP」直接上传。"))
            return
        }

        isInstallingTheme = true
        themeStatusBanner = viaMTP
            ? "正在解析并清理本地主题，准备通过 MTP 上传 \(cleanURLs.count) 项..."
            : "正在解析并导入本地主题 \(cleanURLs.count) 项到 SD 卡 /themes/..."

        Task {
            defer { isInstallingTheme = false }
            do {
                if viaMTP {
                    let sdStorage = try await ensureConnectedMtpSDStorage()
                    var stagedDirs: [URL] = []
                    defer {
                        for d in stagedDirs { try? FileManager.default.removeItem(at: d) }
                    }
                    var uploadSources: [String] = []
                    for url in cleanURLs {
                        let staged = try await themeService.stageLocalTheme(from: url)
                        stagedDirs.append(staged)
                        let children = try FileManager.default.contentsOfDirectory(at: staged, includingPropertiesForKeys: nil)
                        uploadSources.append(contentsOf: children.map(\.path))
                    }
                    try await mtpService.upload(
                        storageId: sdStorage.id,
                        sources: uploadSources,
                        dest: "/themes",
                        isVirtualInstallStorage: false
                    ) { _ in }
                    let msg = "已通过 MTP 导入 \(cleanURLs.count) 个本地主题到 Switch /themes/！"
                    themeStatusBanner = msg
                    appendLog(.success, msg)
                } else if let volume = selectedVolume {
                    for url in cleanURLs {
                        _ = try await themeService.installLocalThemeToSDCard(from: url, volumeURL: volume.url)
                    }
                    let msg = "已导入 \(cleanURLs.count) 个本地主题到 \(volume.url.appendingPathComponent("themes").path)！"
                    themeStatusBanner = msg
                    appendLog(.success, msg)
                }
            } catch {
                themeStatusBanner = nil
                presentError(error)
            }
        }
    }

    private func ensureConnectedMtpSDStorage() async throws -> MtpStorageItem {
        if mtpDevice == nil {
            await scanUSBConflicts()
            let (device, storages) = try await mtpService.connect()
            mtpDevice = device
            mtpStorages = storages
            selectedMtpStorageID = storages.first?.id
            mtpStatusMessage = "已连接：\(device.displayTitle)"
            appendLog(.success, "MTP 已自动连接：\(device.displayTitle)")
        }
        guard let sdStorage = mtpStorages.first(where: { !$0.isDBIVirtualInstallStorage }) ?? mtpStorages.first else {
            throw SwitchUpdaterError.missingSource("MTP 设备未暴露可用 SD 存储分区，请确认 Switch 已在 DBI 中开启 Run MTP responder。")
        }
        return sdStorage
    }

    // MARK: - MCP Diagnostics

    func copyMCPConfigToPasteboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(mcpConfigSnippetJSON, forType: .string)
        mcpVerificationOutput = "已复制 MCP JSON 配置到剪贴板，可直接粘贴到 Claude Desktop / Cursor / Antigravity 的 MCP 配置中。"
    }

    func verifyMCPServer() {
        guard mcpServerExists else {
            mcpVerificationOutput = "未找到 MCP 服务程序：\(mcpExecutablePath)"
            return
        }
        isVerifyingMCP = true
        let execPath = mcpExecutablePath

        Task {
            defer { isVerifyingMCP = false }
            let inputLines = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"SwitchHelperTest","version":"1.0"}}}
            {"jsonrpc":"2.0","method":"notifications/initialized","params":{}}
            {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
            """
            let output = await Task.detached(priority: .userInitiated) {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: execPath)
                let inPipe = Pipe()
                let outPipe = Pipe()
                proc.standardInput = inPipe
                proc.standardOutput = outPipe
                do {
                    try proc.run()
                    inPipe.fileHandleForWriting.write(Data(inputLines.utf8))
                    try? inPipe.fileHandleForWriting.close()
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    return String(data: data, encoding: .utf8) ?? ""
                } catch {
                    return "启动失败：\(error.localizedDescription)"
                }
            }.value

            let lines = output.split(separator: "\n")
            if lines.count >= 2,
               let data = String(lines[1]).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let res = obj["result"] as? [String: Any],
               let tools = res["tools"] as? [[String: Any]] {
                mcpVerificationOutput = "握手成功！MCP Server 正常响应，已注册 \(tools.count) 个可执行工具。"
            } else {
                mcpVerificationOutput = "自检输出：\n\(output)"
            }
        }
    }

    // MARK: - MTP / Switch DBI Finder-style Client

    func scanUSBConflicts() async {
        usbConflicts = await MtpService.scanConflictingUSBProcesses()
    }

    func releaseUSBConflicts() {
        let current = usbConflicts
        Task {
            await MtpService.terminateConflictingProcesses(current)
            await scanUSBConflicts()
            appendLog(.info, "已尝试结束 \(current.count) 个可能占用 USB/MTP 的后台进程。")
        }
    }

    func connectMtp() {
        guard !isMtpConnecting else { return }
        isMtpConnecting = true
        mtpStatusMessage = "正在检测占用进程并连接 MTP 设备..."

        Task {
            await scanUSBConflicts()
            do {
                let (device, storages) = try await mtpService.connect()
                mtpDevice = device
                mtpStorages = storages
                selectedMtpStorageID = storages.first?.id
                mtpCurrentPath = "/"
                mtpSearchQuery = ""
                selectedMtpEntryIDs.removeAll()
                isMtpConnecting = false
                mtpStatusMessage = "已连接：\(device.displayTitle)"
                appendLog(.success, "MTP 已连接：\(device.displayTitle)，识别到 \(storages.count) 个存储分区。")
                await refreshMtpDirectory()
            } catch {
                isMtpConnecting = false
                mtpDevice = nil
                mtpStorages = []
                mtpEntries = []
                selectedMtpEntryIDs.removeAll()
                mtpStatusMessage = "连接失败：\(error.localizedDescription)"
                presentError(error)
            }
        }
    }

    func disconnectMtp() {
        Task {
            await mtpService.disconnect()
            mtpDevice = nil
            mtpStorages = []
            selectedMtpStorageID = nil
            mtpEntries = []
            selectedMtpEntryIDs.removeAll()
            mtpCurrentPath = "/"
            mtpSearchQuery = ""
            mtpStatusMessage = "已断开 MTP 并释放 USB 句柄。"
            appendLog(.info, "已断开 MTP 连接。")
        }
    }

    func selectMtpStorage(id: UInt32) {
        selectedMtpStorageID = id
        mtpCurrentPath = "/"
        mtpSearchQuery = ""
        selectedMtpEntryIDs.removeAll()
        Task {
            await refreshMtpDirectory()
        }
    }

    func refreshMtpDirectory() async {
        guard let sid = selectedMtpStorageID, mtpDevice != nil else {
            mtpEntries = []
            selectedMtpEntryIDs.removeAll()
            return
        }
        isMtpListing = true
        defer { isMtpListing = false }
        do {
            let entries = try await mtpService.listDirectory(storageId: sid, path: mtpCurrentPath)
            mtpEntries = entries
            let validIDs = Set(entries.map(\.id))
            selectedMtpEntryIDs = selectedMtpEntryIDs.intersection(validIDs)
        } catch {
            mtpEntries = []
            selectedMtpEntryIDs.removeAll()
            appendLog(.warning, "读取 MTP 目录 \(mtpCurrentPath) 失败：\(error.localizedDescription)")
        }
    }

    func navigateMtp(to entry: MtpFileEntry) {
        guard entry.isDir else { return }
        navigateMtpToPath(entry.fullPath)
    }

    func navigateMtpToPath(_ path: String) {
        mtpCurrentPath = path.isEmpty ? "/" : path
        mtpSearchQuery = ""
        selectedMtpEntryIDs.removeAll()
        Task {
            await refreshMtpDirectory()
        }
    }

    func navigateMtpUp() {
        guard mtpCurrentPath != "/" else { return }
        let trimmed = mtpCurrentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var parts = trimmed.split(separator: "/").map(String.init)
        if !parts.isEmpty {
            parts.removeLast()
        }
        navigateMtpToPath(parts.isEmpty ? "/" : "/" + parts.joined(separator: "/"))
    }

    func selectAllMtpEntries() {
        selectedMtpEntryIDs = Set(filteredSortedMtpEntries.map(\.id))
    }

    func deselectAllMtpEntries() {
        selectedMtpEntryIDs.removeAll()
    }

    func createMtpFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let sid = selectedMtpStorageID else { return }
        let target = mtpCurrentPath == "/" ? "/\(trimmed)" : "\(mtpCurrentPath)/\(trimmed)"
        Task {
            do {
                try await mtpService.makeDirectory(storageId: sid, path: target)
                appendLog(.success, "已新建 MTP 目录：\(target)")
                await refreshMtpDirectory()
            } catch {
                presentError(error)
            }
        }
    }

    func requestDeleteSelectedMtpEntries() {
        let targets = selectedMtpEntries
        guard !targets.isEmpty else { return }
        pendingDeleteEntries = targets
        showDeleteMtpConfirmAlert = true
    }

    func requestDeleteMtpEntries(_ entries: [MtpFileEntry]) {
        guard !entries.isEmpty else { return }
        pendingDeleteEntries = entries
        showDeleteMtpConfirmAlert = true
    }

    func confirmDeletePendingMtpEntries() {
        let targets = pendingDeleteEntries
        pendingDeleteEntries = []
        showDeleteMtpConfirmAlert = false
        guard !targets.isEmpty, let sid = selectedMtpStorageID else { return }

        let title = targets.count == 1 ? targets[0].name : "批量删除 \(targets.count) 项"
        let taskItem = MtpTransferTaskItem(
            kind: .delete,
            title: title,
            storageId: sid,
            deleteEntries: targets
        )
        mtpQueue.append(taskItem)
        appendLog(.info, "已加入批量删除队列：\(targets.count) 项")
        processMtpQueueIfNeeded()
    }

    func renameMtpEntry(_ entry: MtpFileEntry, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != entry.name, let sid = selectedMtpStorageID else { return }
        Task {
            do {
                try await mtpService.renameObject(
                    storageId: sid,
                    objectId: entry.objectId,
                    path: entry.fullPath,
                    newName: trimmed
                )
                appendLog(.success, "已重命名：\(entry.name) → \(trimmed)")
                await refreshMtpDirectory()
            } catch {
                presentError(error)
            }
        }
    }

    func chooseLocalFilesForMtpUpload() {
        let panel = NSOpenPanel()
        panel.title = "选择要上传到 Switch / MTP 的文件或文件夹"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        enqueueMtpUploads(urls: panel.urls)
    }

    func enqueueMtpUploads(urls: [URL]) {
        guard let sid = selectedMtpStorageID, mtpDevice != nil else {
            presentError(SwitchUpdaterError.missingSource("请先连接 Switch MTP 并选择目标分区"))
            return
        }
        let cleanURLs = urls.filter { !MtpService.isMacJunkPath($0) }
        guard !cleanURLs.isEmpty else {
            appendLog(.warning, "已过滤所有 macOS 隐藏垃圾文件（._* / .DS_Store），无有效文件上传。")
            return
        }

        let dest = mtpCurrentPath
        let isVirtual = selectedMtpStorage?.isDBIVirtualInstallStorage ?? false
        let title = cleanURLs.count == 1
            ? cleanURLs[0].lastPathComponent
            : "批量上传 \(cleanURLs.count) 项（\(cleanURLs.prefix(2).map(\.lastPathComponent).joined(separator: "、"))...）"

        let item = MtpTransferTaskItem(
            kind: .upload,
            title: title,
            storageId: sid,
            sources: cleanURLs.map(\.path),
            destination: dest,
            isVirtualInstallStorage: isVirtual
        )
        mtpQueue.append(item)
        appendLog(.info, "已加入批量上传队列：\(cleanURLs.count) 项 → \(selectedMtpStorage?.displayName ?? "")\(dest)")
        processMtpQueueIfNeeded()
    }

    func downloadSelectedMtpEntries() {
        downloadMtpEntries(selectedMtpEntries)
    }

    func downloadMtpEntries(_ entries: [MtpFileEntry]) {
        guard !entries.isEmpty, let sid = selectedMtpStorageID, mtpDevice != nil else { return }
        let panel = NSOpenPanel()
        panel.title = "选择保存到 Mac 的目标文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let destURL = panel.url else { return }
        let title = entries.count == 1 ? entries[0].name : "批量下载 \(entries.count) 项"
        let taskItem = MtpTransferTaskItem(
            kind: .download,
            title: title,
            storageId: sid,
            sources: entries.map(\.fullPath),
            destination: destURL.path
        )
        mtpQueue.append(taskItem)
        appendLog(.info, "已加入下载队列：\(title) → \(destURL.path)")
        processMtpQueueIfNeeded()
    }

    func cancelActiveMtpTransfer() {
        mtpStatusMessage = "正在取消任务并安全重置 DBI 会话..."
        Task {
            await mtpService.cancelActiveTransfer()
        }
    }

    func clearFinishedMtpTasks() {
        mtpQueue.removeAll { $0.status != .pending && $0.status != .running }
    }

    private func processMtpQueueIfNeeded() {
        guard mtpQueueTask == nil else { return }
        mtpQueueTask = Task { [weak self] in
            guard let self else { return }
            self.isMtpTransferring = true
            defer {
                self.isMtpTransferring = false
                self.mtpActiveProgress = nil
                self.mtpQueueTask = nil
            }

            while let idx = self.mtpQueue.firstIndex(where: { $0.status == .pending }) {
                var taskItem = self.mtpQueue[idx]
                taskItem.status = .running
                self.mtpQueue[idx] = taskItem
                self.mtpStatusMessage = "正在\(taskItem.kind.rawValue)：\(taskItem.title)..."

                do {
                    switch taskItem.kind {
                    case .upload:
                        try await self.mtpService.upload(
                            storageId: taskItem.storageId,
                            sources: taskItem.sources,
                            dest: taskItem.destination,
                            isVirtualInstallStorage: taskItem.isVirtualInstallStorage
                        ) { prog in
                            await MainActor.run {
                                self.mtpActiveProgress = prog
                            }
                        }
                    case .download:
                        try await self.mtpService.download(
                            storageId: taskItem.storageId,
                            sources: taskItem.sources,
                            destDir: taskItem.destination
                        ) { prog in
                            await MainActor.run {
                                self.mtpActiveProgress = prog
                            }
                        }
                    case .delete:
                        try await self.mtpService.deleteObjectsBatch(
                            storageId: taskItem.storageId,
                            entries: taskItem.deleteEntries
                        ) { prog in
                            await MainActor.run {
                                self.mtpActiveProgress = prog
                            }
                        }
                    }

                    if let latestIdx = self.mtpQueue.firstIndex(where: { $0.id == taskItem.id }) {
                        self.mtpQueue[latestIdx].status = .completed
                    }
                    self.appendLog(.success, "\(taskItem.kind.rawValue)完成：\(taskItem.title)")
                    await self.refreshMtpDirectory()
                } catch is CancellationError {
                    if let latestIdx = self.mtpQueue.firstIndex(where: { $0.id == taskItem.id }) {
                        self.mtpQueue[latestIdx].status = .cancelled
                        self.mtpQueue[latestIdx].errorMessage = "已取消并重置 USB 会话"
                    }
                    for pIdx in self.mtpQueue.indices where self.mtpQueue[pIdx].status == .pending {
                        self.mtpQueue[pIdx].status = .cancelled
                    }
                    self.mtpDevice = nil
                    self.mtpStorages = []
                    self.mtpEntries = []
                    self.selectedMtpEntryIDs.removeAll()
                    self.mtpStatusMessage = "已取消操作并重置 DBI 会话，请重新点击「连接 MTP」。"
                    self.appendLog(.warning, "已取消操作：\(taskItem.title)，USB 会话已安全重置。")
                    break
                } catch {
                    if let latestIdx = self.mtpQueue.firstIndex(where: { $0.id == taskItem.id }) {
                        self.mtpQueue[latestIdx].status = .failed
                        self.mtpQueue[latestIdx].errorMessage = error.localizedDescription
                    }
                    self.mtpStatusMessage = "\(taskItem.kind.rawValue)失败：\(error.localizedDescription)"
                    self.presentError(error)
                }
            }

            if self.mtpDevice != nil && !self.mtpQueue.contains(where: { $0.status == .cancelled || $0.status == .failed }) {
                self.mtpStatusMessage = "全部任务完成（已连接：\(self.mtpDevice?.displayTitle ?? "MTP")）"
            }
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func copyLogsToPasteboard() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let text = logs.map { "[\(formatter.string(from: $0.timestamp))] [\($0.level.rawValue.uppercased())] \($0.message)" }
            .joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func currentDeploymentOptions() -> DeploymentOptions {
        let selectedNames = Set(preserveItems.filter(\.isSelected).map(\.name))
        return DeploymentOptions(
            preserveTopLevelNames: selectedNames,
            preserveHekateIPLConfig: preserveHekateIPLConfig,
            preserveAtmosphereHosts: preserveAtmosphereHosts,
            cleanJunkAfterDeploy: cleanJunkAfterDeploy,
            stripExtendedAttributes: stripExtendedAttributes
        )
    }

    private func presentError(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = message
        statusText = "操作出错"
        appendLog(.error, message)
    }

    private func appendLog(_ level: LogEntry.Level, _ message: String) {
        logs.append(LogEntry(level: level, message: message))
    }
}

private func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}
