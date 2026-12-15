import SwiftUI
import SwitchUpdaterCore
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } detail: {
            DetailContainerView(viewModel: viewModel)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await viewModel.refreshVolumes(logIfEmpty: true) }
                } label: {
                    Label("刷新磁盘", systemImage: "arrow.clockwise")
                }
                .help("手动扫描已挂载的 Switch SD 卡 (⌘R)")

                if let vol = viewModel.selectedVolume, !vol.isCustomFolder {
                    Button {
                        viewModel.ejectSelectedVolume()
                    } label: {
                        Label("安全推出", systemImage: "eject")
                    }
                    .disabled(viewModel.isBusy)
                    .help("刷新缓存并安全推出 SD 卡")
                }
            }
        }
        .sheet(isPresented: $viewModel.showPlanSheet) {
            if let plan = viewModel.pendingPlan {
                UpdatePlanConfirmationSheet(
                    plan: plan,
                    onConfirm: { viewModel.confirmAndExecutePlan() },
                    onCancel: { viewModel.cancelPendingPlan() }
                )
            }
        }
        .sheet(isPresented: $viewModel.showAddSourceSheet) {
            AddPackSourceSheet(
                onSave: { newSource in
                    viewModel.addCustomPackSource(newSource)
                    viewModel.showAddSourceSheet = false
                },
                onCancel: {
                    viewModel.showAddSourceSheet = false
                }
            )
        }
        .sheet(isPresented: $viewModel.showSourceGuideSheet) {
            SourceGuideSheet(
                configPath: viewModel.sourcesConfigPath,
                guideText: viewModel.sourcesGuideText,
                onOpenConfig: { viewModel.openSourcesConfigInFinder() },
                onClose: { viewModel.showSourceGuideSheet = false }
            )
        }
        .sheet(isPresented: $viewModel.showNewMtpFolderSheet) {
            TextInputSheet(
                title: "新建 MTP 文件夹",
                label: "文件夹名称",
                initialValue: "",
                confirmTitle: "创建",
                onConfirm: { name in
                    viewModel.showNewMtpFolderSheet = false
                    viewModel.createMtpFolder(name: name)
                },
                onCancel: {
                    viewModel.showNewMtpFolderSheet = false
                }
            )
        }
        .sheet(item: $viewModel.renameTargetEntry) { entry in
            TextInputSheet(
                title: "重命名项目",
                label: "新名称",
                initialValue: entry.name,
                confirmTitle: "保存",
                onConfirm: { newName in
                    viewModel.renameTargetEntry = nil
                    viewModel.renameMtpEntry(entry, newName: newName)
                },
                onCancel: {
                    viewModel.renameTargetEntry = nil
                }
            )
        }
        .sheet(item: $viewModel.selectedThemeForPreview) { theme in
            ThemePreviewSheet(
                theme: theme,
                hasVolume: viewModel.selectedVolume != nil,
                hasMTP: viewModel.mtpDevice != nil,
                onInstallToSD: {
                    viewModel.selectedThemeForPreview = nil
                    viewModel.installThemeToSDCard(theme)
                },
                onInstallViaMTP: {
                    viewModel.selectedThemeForPreview = nil
                    viewModel.installThemeViaMTP(theme)
                },
                onClose: { viewModel.selectedThemeForPreview = nil }
            )
        }
        .sheet(isPresented: $viewModel.showAddThemeSourceSheet) {
            AddThemeSourceSheet(
                onSave: { newSource in
                    viewModel.addCustomThemeSource(newSource)
                    viewModel.showAddThemeSourceSheet = false
                },
                onCancel: {
                    viewModel.showAddThemeSourceSheet = false
                }
            )
        }
        .sheet(item: $viewModel.selectedCrashReportForDetail) { report in
            CrashReportDetailSheet(
                report: report,
                onDisable: {
                    if let pid = report.programID {
                        viewModel.disableCrashModule(programID: pid)
                    }
                    viewModel.selectedCrashReportForDetail = nil
                },
                onRemove: {
                    if let pid = report.programID {
                        viewModel.removeCrashModule(programID: pid)
                    }
                    viewModel.selectedCrashReportForDetail = nil
                },
                onClose: { viewModel.selectedCrashReportForDetail = nil }
            )
        }
        .alert("操作失败", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert("确认删除 MTP 项目", isPresented: $viewModel.showDeleteMtpConfirmAlert) {
            Button("取消", role: .cancel) {
                viewModel.pendingDeleteEntries = []
            }
            Button("删除", role: .destructive) {
                viewModel.confirmDeletePendingMtpEntries()
            }
        } message: {
            let count = viewModel.pendingDeleteEntries.count
            let preview = viewModel.pendingDeleteEntries.prefix(3).map(\.name).joined(separator: "、")
            Text(count == 1 ? "确定要从 Switch 删除「\(preview)」吗？此操作不可撤销。" : "确定要从 Switch 批量删除 \(count) 个项目（\(preview)...）吗？此操作不可撤销。")
        }
        .alert("确认回滚快照", isPresented: $viewModel.showRestoreSnapshotConfirm) {
            Button("取消", role: .cancel) {
                viewModel.pendingRestoreSnapshot = nil
            }
            Button("确认回滚", role: .destructive) {
                viewModel.confirmRestoreSnapshot()
            }
        } message: {
            if let snap = viewModel.pendingRestoreSnapshot {
                Text("将把当前 SD 卡上的系统引导文件恢复为快照「\(snap.id)」的状态（emuMMC、Nintendo 与勾选保留项保持不动）。")
            }
        }
    }
}

private struct SidebarView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        List(selection: $viewModel.selectedTab) {
            Section("功能") {
                ForEach(SidebarTab.allCases) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .tag(tab)
                }
            }

            Section {
                if viewModel.volumes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("未检测到外置 SD 卡")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button {
                            Task { await viewModel.refreshVolumes(logIfEmpty: true) }
                        } label: {
                            Label("点击刷新检测", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(viewModel.volumes) { volume in
                        VolumeSidebarRow(
                            volume: volume,
                            isSelected: volume.id == viewModel.selectedVolumeID
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            viewModel.selectVolume(id: volume.id)
                        }
                    }
                }

                Button {
                    viewModel.chooseCustomSDDirectory()
                } label: {
                    Label("选择其他目录...", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.link)
                .font(.callout)
            } header: {
                HStack {
                    Text("目标 SD 卡")
                    Spacer()
                    Button {
                        Task { await viewModel.refreshVolumes(logIfEmpty: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help("立即刷新列表")
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct VolumeSidebarRow: View {
    let volume: SDVolumeInfo
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: volume.isCustomFolder ? "folder.fill" : "sdcard.fill")
                    .foregroundStyle(isSelected ? Color.accentColor : (volume.isLikelySwitchSD ? Color.green : Color.secondary))
                    .font(.title3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(volume.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(volume.filesystem)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }

            if volume.totalCapacityBytes > 0 {
                ProgressView(value: volume.usedRatio)
                    .progressViewStyle(.linear)
                    .tint(volume.usedRatio > 0.9 ? .orange : .accentColor)

                Text("可用 \(formatBytes(volume.availableCapacityBytes)) / 共 \(formatBytes(volume.totalCapacityBytes))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if volume.isLikelySwitchSD {
                HStack(spacing: 4) {
                    if volume.hasEmuMMC {
                        BadgePill(text: "emuMMC", color: .blue)
                    }
                    if volume.hasNintendo {
                        BadgePill(text: "Nintendo", color: .purple)
                    }
                    if volume.hasAtmosphere {
                        BadgePill(text: "大气层", color: .green)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }
}

private struct DetailContainerView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        switch viewModel.selectedTab {
        case .update:
            UpdateDetailView(viewModel: viewModel)
        case .mtp:
            MtpTransferDetailView(viewModel: viewModel)
        case .themes:
            ThemeCenterDetailView(viewModel: viewModel)
        case .cleaner:
            CleanerAndDiagnosticsView(viewModel: viewModel)
        case .mcp:
            MCPServerDetailView(viewModel: viewModel)
        case .logs:
            LogsDetailView(viewModel: viewModel)
        }
    }
}

private struct ConnectionGuideBox: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("请使用任意一种方法将 Switch 的储存卡连接至电脑：")
                .font(.callout.weight(.semibold))

            VStack(alignment: .leading, spacing: 4) {
                Text("方法一：通过 Hekate USB 工具挂载（免拆卡）")
                    .font(.callout.weight(.medium))
                Text("1、Switch 关机后，在按下【电源键】开机时，立马长按【音量减】不松手，直至进入 Hekate 界面；\n2、使用数据线连接 Switch 和电脑；\n3、依次点击 Hekate 界面的【工具 (Tools)】--【USB工具 (USB Tools)】--【SD卡 (SD Card)】；\n4、此时你的电脑即可识别到 Switch 的储存卡。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("方法二：读卡器直插")
                    .font(.callout.weight(.medium))
                Text("拔出 Switch 储存卡，直接使用读卡器将其连接至电脑。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("方法三：特斯拉菜单快捷挂载")
                    .font(.callout.weight(.medium))
                Text("若你的特斯拉菜单自带重启/挂载到 Hekate SD 卡功能，可直接挂载并连接 Switch 和电脑。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Label("连接或插卡完成后，请点击「刷新磁盘 (⌘R)」手动检测。", systemImage: "arrow.clockwise.circle")
                .font(.caption)
                .foregroundStyle(.blue)
                .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }
}

private struct UpdateDetailView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Form {
            targetSection
            sourceSection
            preserveSection
            macHygieneSection

            if viewModel.isBusy {
                Section("执行进度") {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: viewModel.progressValue)
                        Text(viewModel.statusText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            if let success = viewModel.lastSuccessMessage {
                Section("完成提示") {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(success, systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .font(.callout)
                        Text("若开机后仍有文件夹识别异常，可先进入 Hekate → Tools → Arch bit • RCM • Touch → Fix Archive Bit；如报错可在「诊断、备份与清理」中查看崩溃分析或一键回滚。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                HStack {
                    Text(viewModel.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        viewModel.prepareAndShowUpdatePlan()
                    } label: {
                        Label("预览变更并开始更新", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!viewModel.canPreparePlan)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("更新大气层")
    }

    @ViewBuilder
    private var targetSection: some View {
        Section("目标 SD 卡") {
            if let vol = viewModel.selectedVolume {
                LabeledContent("当前卷名称") {
                    HStack(spacing: 6) {
                        Text(vol.name).fontWeight(.medium)
                        if vol.isLikelySwitchSD {
                            BadgePill(text: "已识别 Switch 卡", color: .green)
                        }
                    }
                }
                LabeledContent("挂载路径") {
                    Text(vol.url.path)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("文件系统") {
                    HStack(spacing: 6) {
                        Text(vol.filesystem)
                        if !vol.isSupportedSwitchFilesystem && !vol.isCustomFolder {
                            BadgePill(text: "建议使用 FAT32 / exFAT", color: .orange)
                        }
                    }
                }

                if vol.hasSwitchVolumeNameConflict {
                    Label(
                        "注意：你的 SD 卡卷标名为 \"SWITCH\"，与根目录 /switch 文件夹同名，部分自制软件在 Mac 下可能受影响，建议以后改名为 SWITCH_SD。",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)
                    .font(.callout)
                }

                DisclosureGroup("查看如何连接 Switch 储存卡（三种方法）") {
                    ConnectionGuideBox()
                }
            } else {
                HStack {
                    Label("尚未检测到 Switch SD 卡，接好后请点击刷新。", systemImage: "sdcard")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新磁盘") {
                        Task { await viewModel.refreshVolumes(logIfEmpty: true) }
                    }
                    Button("手动选择目录...") {
                        viewModel.chooseCustomSDDirectory()
                    }
                }

                ConnectionGuideBox()
            }
        }
    }

    @ViewBuilder
    private var sourceSection: some View {
        Section("更新包来源") {
            Picker("来源方式", selection: $viewModel.sourceMode) {
                ForEach(UpdateSourceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch viewModel.sourceMode {
            case .onlinePack:
                onlinePackControls
            case .localPackage:
                localSourceControls
            case .githubOfficial:
                githubSourceControls
            }
        }
    }

    @ViewBuilder
    private var onlinePackControls: some View {
        HStack {
            Text("内置中文及常用整合包（支持自定义扩充）")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                viewModel.showSourceGuideSheet = true
            } label: {
                Label("如何新增来源", systemImage: "questionmark.circle")
            }
            .buttonStyle(.link)
            .font(.caption)

            Menu("管理配置") {
                Button("打开 sources.json 所在目录") {
                    viewModel.openSourcesConfigInFinder()
                }
                Button("重新从磁盘加载配置") {
                    viewModel.reloadSourcesFromDisk()
                }
                Divider()
                Button("恢复默认内置来源") {
                    viewModel.restoreBuiltInSources()
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button {
                viewModel.showAddSourceSheet = true
            } label: {
                Label("新增来源", systemImage: "plus")
            }
        }

        ForEach(viewModel.packSources) { source in
            let isSelected = source.id == viewModel.selectedPackSourceID
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(source.name)
                            .fontWeight(isSelected ? .semibold : .regular)
                        BadgePill(
                            text: source.languageTag,
                            color: source.languageTag.contains("中文") ? .green : .blue
                        )
                        if !source.isBuiltIn {
                            BadgePill(text: "自定义", color: .purple)
                        }
                    }
                    Text(source.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if source.kind == .githubRelease, let owner = source.owner, let repo = source.repo {
                        Text("GitHub: \(owner)/\(repo)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    } else if let direct = source.directURL {
                        Text("直链: \(direct)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let home = source.homepageURL, let url = URL(string: home) {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .help("打开项目主页")
                }

                if !source.isBuiltIn {
                    Button(role: .destructive) {
                        viewModel.deletePackSource(id: source.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .help("删除此自定义来源")
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                viewModel.selectPackSource(id: source.id)
            }
        }

        HStack {
            Text("GitHub 加速前缀（可选）")
            TextField("留空直连，仅作用于 GitHub 源，例如 https://ghfast.top/", text: $viewModel.githubMirrorPrefix)
                .textFieldStyle(.roundedBorder)
        }

        if let selected = viewModel.selectedPackSource, selected.kind == .githubRelease {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    if let release = viewModel.selectedPackRelease {
                        Label(
                            "最新版本：\(release.tagName)（\(release.publishedAt.prefix(10))）",
                            systemImage: "checkmark.circle.fill"
                        )
                        .foregroundStyle(.green)
                        .font(.callout)
                    } else {
                        Text("点击右侧按钮检查该整合包在 GitHub 上的最新版本")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if viewModel.isFetchingPackRelease {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("检查最新版本") {
                        Task { await viewModel.fetchSelectedPackRelease() }
                    }
                }
            }

            if !viewModel.matchedPackAssets.isEmpty {
                Picker("选择压缩包文件", selection: Binding(
                    get: { viewModel.selectedAssetID ?? viewModel.matchedPackAssets.first?.id ?? 0 },
                    set: { viewModel.selectedAssetID = $0 }
                )) {
                    ForEach(viewModel.matchedPackAssets) { asset in
                        Text("\(asset.name)（\(formatBytes(asset.size))）").tag(asset.id)
                    }
                }
            }
        } else if let selected = viewModel.selectedPackSource, selected.kind == .directArchiveURL {
            Label("该来源使用国内高速直链下载，点击下方「预览变更并开始更新」即可拉取部署。", systemImage: "link.circle.fill")
                .font(.callout)
                .foregroundStyle(.blue)
        }
    }

    @ViewBuilder
    private var localSourceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "archivebox.fill")
                    .font(.title2)
                    .foregroundStyle(viewModel.isDropTargeted ? Color.accentColor : Color.secondary)

                VStack(alignment: .leading, spacing: 3) {
                    if let source = viewModel.localSourceURL {
                        Text(source.lastPathComponent)
                            .fontWeight(.medium)
                        Text(source.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("拖入大气层整合包（.zip / .7z / .rar 或已解压文件夹）")
                            .fontWeight(.medium)
                        Text("自动剥离外层套娃文件夹，并清除包内 ._* / .DS_Store")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if viewModel.isPreparingLocalPackage {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("选择文件/文件夹...") {
                        viewModel.chooseLocalPackage()
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        viewModel.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                        style: StrokeStyle(lineWidth: 1.5, dash: [5])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(viewModel.isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
                    )
            )
            .onDrop(of: [.fileURL], isTargeted: $viewModel.isDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil)
                    else { return }
                    Task { @MainActor in
                        viewModel.loadLocalPackage(from: url)
                    }
                }
                return true
            }

            if !viewModel.stagedPreviewItems.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("已识别根目录内容：\(viewModel.stagedPreviewItems.joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var githubSourceControls: some View {
        Toggle("包含 Atmosphère Pre-release 预发布版", isOn: $viewModel.includePreReleases)

        Toggle("自动将 Hekate 主程序复制为根目录 payload.bin（硬破芯片机推荐）", isOn: $viewModel.copyHekateAsPayloadBin)

        HStack {
            Text("GitHub 加速前缀（可选）")
            TextField("留空则直连 GitHub，例如 https://ghfast.top/", text: $viewModel.githubMirrorPrefix)
                .textFieldStyle(.roundedBorder)
        }

        HStack {
            VStack(alignment: .leading, spacing: 4) {
                if let atmo = viewModel.atmosphereRelease, let hekate = viewModel.hekateRelease {
                    Label("Atmosphère: \(atmo.tagName)（\(atmo.isPreRelease ? "预发布" : "正式版")）", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                    Label("Hekate: \(hekate.tagName)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                } else {
                    Text("点击右侧按钮拉取 GitHub 官方最新版 Atmosphère 与 Hekate")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if viewModel.isFetchingReleases {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("拉取最新版本") {
                    Task { await viewModel.fetchOfficialReleases() }
                }
            }
        }
    }

    @ViewBuilder
    private var preserveSection: some View {
        Section {
            if viewModel.preserveItems.isEmpty {
                Text("连接目标 SD 卡并点击刷新后，将自动列出根目录内容供勾选保留项。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.preserveItems) { item in
                    HStack(spacing: 10) {
                        if item.isCoreProtected {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.orange)
                                .frame(width: 18)
                        } else {
                            Toggle("", isOn: Binding(
                                get: { item.isSelected },
                                set: { viewModel.togglePreserveItem(id: item.id, isSelected: $0) }
                            ))
                            .labelsHidden()
                            .frame(width: 18)
                        }

                        Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                            .foregroundStyle(item.isCoreProtected ? .blue : .secondary)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .fontWeight(item.isCoreProtected ? .semibold : .regular)
                            if let note = item.note {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Text(item.isSelected ? "保留" : "将被新包替换/清理")
                            .font(.caption)
                            .foregroundStyle(item.isSelected ? .green : .secondary)
                    }
                }
            }

            Toggle("保留原有 bootloader/hekate_ipl.ini（官方纯净版推荐开启，整合包建议关闭）", isOn: $viewModel.preserveHekateIPLConfig)
            Toggle("保留原有 atmosphere/hosts（保留屏蔽任天堂服务器配置）", isOn: $viewModel.preserveAtmosphereHosts)
        } header: {
            Text("保留目录与子配置策略")
        } footer: {
            Text("emuMMC 与 Nintendo 始终强制锁定保留；JKSV 为手动导出的游戏存档备份、warmboot_mariko 为休眠唤醒缓存均建议保留；themes 主题素材库可按需关闭。")
        }
    }

    @ViewBuilder
    private var macHygieneSection: some View {
        Section("安全备份与 macOS 防踩坑处理") {
            Toggle("更新前自动备份旧系统文件快照（不含 emuMMC/Nintendo，支持一键回滚）", isOn: $viewModel.createSnapshotBeforeUpdate)
            Toggle("写入后自动清理全卡 ._* / .DS_Store 隐藏垃圾文件", isOn: $viewModel.cleanJunkAfterDeploy)
            Toggle("清除新写入 CFW 目录的 macOS 扩展属性（xattr）", isOn: $viewModel.stripExtendedAttributes)
                .disabled(!viewModel.cleanJunkAfterDeploy)
            Toggle("更新完成后自动安全推出 SD 卡", isOn: $viewModel.autoEjectAfterDeploy)
                .disabled(viewModel.selectedVolume?.isCustomFolder ?? true)
        }
    }
}

private struct ThemeCenterDetailView: View {
    @ObservedObject var viewModel: AppViewModel

    private let gridColumns = [
        GridItem(.adaptive(minimum: 230, maximum: 290), spacing: 14)
    ]

    var body: some View {
        VStack(spacing: 0) {
            themeTopToolbar
            Divider()

            if let banner = viewModel.themeStatusBanner {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Text(banner)
                        .font(.callout)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.08))
                Divider()
            }

            if viewModel.isLoadingThemes && viewModel.themeItems.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在拉取主题缩略图与列表...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.themeItems.isEmpty {
                ContentUnavailableView {
                    Label("暂无加载主题", systemImage: "paintpalette")
                } description: {
                    Text("点击右上角「搜索 / 刷新」从 Themezer 获取 Switch 主题缩略图，或直接拖入本地 .zip / .nxtheme 主题。")
                } actions: {
                    Button("加载主题库") {
                        Task { await viewModel.fetchThemes(resetPage: true) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 14) {
                            ForEach(viewModel.themeItems) { item in
                                ThemeCardView(
                                    theme: item,
                                    isInstalling: viewModel.isInstallingTheme,
                                    hasVolume: viewModel.selectedVolume != nil,
                                    onPreview: { viewModel.selectedThemeForPreview = item },
                                    onInstallSD: { viewModel.installThemeToSDCard(item) },
                                    onInstallMTP: { viewModel.installThemeViaMTP(item) }
                                )
                            }
                        }
                        .padding(16)
                    }

                    if viewModel.themeDropTargeted {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [6]))
                            .background(Color.accentColor.opacity(0.08))
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $viewModel.themeDropTargeted) { providers in
                    var collected: [URL] = []
                    let group = DispatchGroup()
                    for provider in providers {
                        group.enter()
                        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                            defer { group.leave() }
                            if let data = item as? Data,
                               let url = URL(dataRepresentation: data, relativeTo: nil) {
                                collected.append(url)
                            }
                        }
                    }
                    group.notify(queue: .main) {
                        if !collected.isEmpty {
                            let useMTP = viewModel.selectedVolume == nil
                            viewModel.importLocalThemes(urls: collected, viaMTP: useMTP)
                        }
                    }
                    return true
                }
            }
        }
        .navigationTitle("Switch 主题中心")
        .onAppear {
            if viewModel.themeItems.isEmpty && !viewModel.isLoadingThemes {
                Task { await viewModel.fetchThemes(resetPage: true) }
            }
        }
    }

    @ViewBuilder
    private var themeTopToolbar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("主题来源", selection: Binding(
                    get: { viewModel.selectedThemeSourceID ?? viewModel.themeSources.first?.id ?? "" },
                    set: { viewModel.selectThemeSource(id: $0) }
                )) {
                    ForEach(viewModel.themeSources) { src in
                        Text(src.name).tag(src.id)
                    }
                }
                .frame(maxWidth: 260)

                if viewModel.selectedThemeSource?.kind == .themezerSingleThemes {
                    Picker("页面类型", selection: $viewModel.themeTargetFilter) {
                        ForEach(SwitchThemeTargetFilter.allCases) { f in
                            Text(f.title).tag(f)
                        }
                    }
                    .frame(maxWidth: 160)
                    .onChange(of: viewModel.themeTargetFilter) { _, _ in
                        Task { await viewModel.fetchThemes(resetPage: true) }
                    }
                }

                TextField("搜索主题关键字（如 Zelda, Mario, Dark）...", text: $viewModel.themeSearchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await viewModel.fetchThemes(resetPage: true) }
                    }

                Button("搜索 / 刷新") {
                    Task { await viewModel.fetchThemes(resetPage: true) }
                }
                .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 8) {
                Menu {
                    Button("安装 NXThemesInstaller.nro 到 SD 卡 /switch/") {
                        viewModel.installNXThemesInstallerToSD()
                    }
                    .disabled(viewModel.selectedVolume == nil)

                    Button("通过 MTP 一键部署 NXThemesInstaller.nro 到 /switch/") {
                        viewModel.installNXThemesInstallerViaMTP()
                    }
                } label: {
                    Label("部署 NXThemesInstaller", systemImage: "arrow.down.app.fill")
                }
                .disabled(viewModel.isInstallingTheme)

                Menu {
                    Button("导入本地主题到 SD 卡 /themes/...") {
                        viewModel.chooseAndImportLocalThemes(viaMTP: false)
                    }
                    .disabled(viewModel.selectedVolume == nil)

                    Button("导入本地主题并通过 MTP 上传到 /themes/...") {
                        viewModel.chooseAndImportLocalThemes(viaMTP: true)
                    }
                } label: {
                    Label("导入本地主题 (.zip / .nxtheme)", systemImage: "square.and.arrow.down")
                }
                .disabled(viewModel.isInstallingTheme)

                if viewModel.mtpDevice != nil {
                    BadgePill(text: "MTP 已连接", color: .green)
                } else {
                    Button("连接 MTP") {
                        viewModel.connectMtp()
                    }
                }

                Spacer()

                if viewModel.selectedThemeSource?.kind != .themezerHexList &&
                    viewModel.selectedThemeSource?.kind != .directThemeArchive {
                    HStack(spacing: 6) {
                        Button("上一页") {
                            if viewModel.themePage > 1 {
                                viewModel.themePage -= 1
                                Task { await viewModel.fetchThemes() }
                            }
                        }
                        .disabled(viewModel.themePage <= 1 || viewModel.isLoadingThemes)

                        Text("第 \(viewModel.themePage) 页")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button("下一页") {
                            viewModel.themePage += 1
                            Task { await viewModel.fetchThemes() }
                        }
                        .disabled(viewModel.isLoadingThemes)
                    }
                }

                Button {
                    viewModel.openThemeSourcesConfigInFinder()
                } label: {
                    Label("配置文件", systemImage: "doc.text")
                }

                Button {
                    viewModel.showAddThemeSourceSheet = true
                } label: {
                    Label("新增主题源", systemImage: "plus")
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private struct ThemeCardView: View {
    let theme: SwitchThemeItem
    let isInstalling: Bool
    let hasVolume: Bool
    let onPreview: () -> Void
    let onInstallSD: () -> Void
    let onInstallMTP: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                AsyncImage(url: theme.thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(16.0 / 9.0, contentMode: .fill)
                    case .failure:
                        ZStack {
                            Color.secondary.opacity(0.12)
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                    case .empty:
                        ZStack {
                            Color.secondary.opacity(0.08)
                            ProgressView().controlSize(.small)
                        }
                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                    @unknown default:
                        Color.secondary.opacity(0.1)
                            .aspectRatio(16.0 / 9.0, contentMode: .fill)
                    }
                }
                .frame(height: 132)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture(perform: onPreview)

                BadgePill(
                    text: theme.isPack ? "整套 (\(max(1, theme.subThemes.count))页)" : (theme.target ?? "单页"),
                    color: theme.isPack ? .blue : .purple
                )
                .padding(6)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(theme.name)
                    .font(.headline)
                    .lineLimit(1)
                HStack {
                    Text("作者：\(theme.author)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if theme.downloadCount > 0 {
                        Label("\(theme.downloadCount)", systemImage: "arrow.down.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 6) {
                Button("预览", action: onPreview)
                    .controlSize(.small)
                Spacer()
                Button("MTP 安装", action: onInstallMTP)
                    .controlSize(.small)
                    .disabled(isInstalling)
                Button("装到 SD", action: onInstallSD)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!hasVolume || isInstalling)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct ThemePreviewSheet: View {
    let theme: SwitchThemeItem
    let hasVolume: Bool
    let hasMTP: Bool
    let onInstallToSD: () -> Void
    let onInstallViaMTP: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(theme.name)
                        .font(.title3.bold())
                    Text("作者：\(theme.author) · 下载次数：\(theme.downloadCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let pageURL = theme.pageURL {
                    Link("在网页查看", destination: pageURL)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let previewURL = theme.previewURL ?? theme.thumbnailURL {
                        AsyncImage(url: previewURL) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            default:
                                ProgressView()
                                    .frame(maxWidth: .infinity, minHeight: 200)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: 260)
                    }

                    if !theme.description.isEmpty {
                        Text(theme.description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    if !theme.subThemes.isEmpty {
                        Text("包含页面（共 \(theme.subThemes.count) 项）")
                            .font(.headline)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                            ForEach(theme.subThemes) { sub in
                                VStack(alignment: .leading, spacing: 4) {
                                    AsyncImage(url: sub.thumbnailURL) { phase in
                                        if case .success(let img) = phase {
                                            img.resizable().aspectRatio(16.0 / 9.0, contentMode: .fill)
                                        } else {
                                            Color.secondary.opacity(0.1).aspectRatio(16.0 / 9.0, contentMode: .fill)
                                        }
                                    }
                                    .frame(height: 85)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                    Text(sub.target.isEmpty ? sub.name : "\(sub.target) · \(sub.name)")
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 420)

            HStack {
                Button("关闭", role: .cancel, action: onClose)
                Spacer()
                Button(hasMTP ? "通过 MTP 传到 Switch /themes/" : "连接 MTP 并传到 /themes/", action: onInstallViaMTP)
                Button("安装到 SD 卡 /themes/", action: onInstallToSD)
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasVolume)
            }
        }
        .padding(20)
        .frame(width: 640)
    }
}

private final class AddThemeSourceDraft: ObservableObject {
    @Published var name = ""
    @Published var description = ""
    @Published var mode: ThemeSourceKind = .themezerHexList
    @Published var hexIDsInput = ""
    @Published var directURL = ""
    @Published var thumbnailURL = ""
    @Published var homepageURL = ""

    var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if mode == .themezerHexList {
            return !parsedHexIDs.isEmpty
        } else {
            return URL(string: directURL.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        }
    }

    var parsedHexIDs: [String] {
        hexIDsInput
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func build() -> ThemeSourceDefinition {
        let id = "custom-theme-\(Int(Date().timeIntervalSince1970))"
        return ThemeSourceDefinition(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "自定义 Switch 主题来源"
                : description.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: mode,
            hexIds: mode == .themezerHexList ? parsedHexIDs : nil,
            directURL: mode == .directThemeArchive ? directURL.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            thumbnailURL: thumbnailURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : thumbnailURL.trimmingCharacters(in: .whitespacesAndNewlines),
            homepageURL: homepageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : homepageURL.trimmingCharacters(in: .whitespacesAndNewlines),
            isBuiltIn: false
        )
    }
}

private struct AddThemeSourceSheet: View {
    @ObservedObject private var draft = AddThemeSourceDraft()
    let onSave: (ThemeSourceDefinition) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新增 Switch 主题源")
                .font(.title3.bold())

            Form {
                TextField("来源名称", text: $draft.name, prompt: Text("例如：我收藏的主题合集"))
                TextField("说明（可选）", text: $draft.description)

                Picker("来源类型", selection: $draft.mode) {
                    Text("Themezer Pack ID 合集").tag(ThemeSourceKind.themezerHexList)
                    Text("直链压缩包 (.zip / .nxtheme)").tag(ThemeSourceKind.directThemeArchive)
                }
                .pickerStyle(.segmented)

                if draft.mode == .themezerHexList {
                    TextField("Themezer Pack Hex ID 列表（逗号分隔）", text: $draft.hexIDsInput, prompt: Text("例如：186AA, 682, 683"))
                } else {
                    TextField("主题包下载地址", text: $draft.directURL, prompt: Text("https://.../my-theme.zip"))
                    TextField("缩略图预览 URL（可选）", text: $draft.thumbnailURL, prompt: Text("https://.../preview.jpg"))
                }
                TextField("主页 URL（可选）", text: $draft.homepageURL)
            }
            .formStyle(.grouped)
            .frame(height: 300)

            HStack {
                Spacer()
                Button("取消", role: .cancel, action: onCancel)
                Button("保存") { onSave(draft.build()) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.isValid)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

private struct CleanerAndDiagnosticsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Form {
            crashDiagnosticsSection
            snapshotsSection
            macJunkCleanerSection
            archiveBitGuideSection
        }
        .formStyle(.grouped)
        .navigationTitle("诊断、备份与清理")
        .onAppear {
            viewModel.reloadSnapshots()
            if viewModel.selectedVolume != nil && viewModel.crashReports.isEmpty {
                Task { await viewModel.scanCrashReports() }
            }
        }
    }

    @ViewBuilder
    private var crashDiagnosticsSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动解析 /atmosphere/crash_reports 与 fatal_reports")
                        .font(.callout.weight(.medium))
                    if viewModel.erptReportCount > 0 {
                        Text("另检测到 \(viewModel.erptReportCount) 份 erpt 二进制日志")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if viewModel.isScanningCrashes {
                    ProgressView().controlSize(.small)
                } else {
                    Button("扫描崩溃日志") {
                        Task { await viewModel.scanCrashReports() }
                    }
                    .disabled(viewModel.selectedVolume == nil)
                }
                if !viewModel.crashReports.isEmpty {
                    Button("清空日志", role: .destructive) {
                        viewModel.clearAllCrashReports()
                    }
                }
            }

            if viewModel.selectedVolume == nil {
                Text("请先在左侧选择或刷新连接 Switch SD 卡。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if viewModel.crashReports.isEmpty {
                Label("未检测到崩溃日志（crash_reports / fatal_reports 为空）。", systemImage: "checkmark.shield.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            } else {
                ForEach(viewModel.crashReports) { report in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            BadgePill(
                                text: report.severity.rawValue,
                                color: report.severity == .high ? .red : (report.severity == .medium ? .orange : .blue)
                            )
                            Text(report.moduleName)
                                .font(.headline)
                            Spacer()
                            Text(report.fileName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        if let pid = report.programID {
                            Text("Program ID: \(pid) · \(report.errorDesc ?? "未知错误")")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        Text(report.diagnosis)
                            .font(.callout)
                        Text("建议：\(report.suggestion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Button("查看原始日志") {
                                viewModel.selectedCrashReportForDetail = report
                            }
                            .controlSize(.small)

                            if let pid = report.programID, report.moduleFolderExists && !report.isSystemTitle {
                                Button("禁用该模块") {
                                    viewModel.disableCrashModule(programID: pid)
                                }
                                .controlSize(.small)

                                Button("移除该模块", role: .destructive) {
                                    viewModel.removeCrashModule(programID: pid)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            Text("开机报错 Crash Report 智能诊断与急救")
        }
    }

    @ViewBuilder
    private var snapshotsSection: some View {
        Section {
            HStack {
                Text("保存旧版 atmosphere / bootloader / switch 快照，出错时可一键退回（不动游戏与存档）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("立即创建快照") {
                    viewModel.createManualSnapshot()
                }
                .disabled(viewModel.selectedVolume == nil || viewModel.isBusy)
            }

            if viewModel.snapshots.isEmpty {
                Text("暂无快照记录；开启「更新前自动备份快照」后，每次更新都会自动留存。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.snapshots) { snap in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(snap.volumeName) · \(snap.note)")
                                .font(.callout.weight(.medium))
                            Text("\(formatDate(snap.createdAt)) · \(formatBytes(snap.totalBytes)) · \(snap.backedUpItems.joined(separator: ", "))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("一键回滚") {
                            viewModel.requestRestoreSnapshot(snap)
                        }
                        .disabled(viewModel.selectedVolume == nil || viewModel.isBusy)
                        .controlSize(.small)

                        Button(role: .destructive) {
                            viewModel.deleteSnapshot(snap)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                }
            }
        } header: {
            Text("系统快照备份与一键回滚")
        }
    }

    @ViewBuilder
    private var macJunkCleanerSection: some View {
        Section("一键清理 Mac 隐藏垃圾（不动游戏和系统）") {
            if let vol = viewModel.selectedVolume {
                LabeledContent("当前目标", value: "\(vol.name) (\(vol.url.path))")
            } else {
                Text("请先选择或刷新连接 Switch SD 卡。")
                    .foregroundStyle(.secondary)
                ConnectionGuideBox()
            }

            Toggle("同时清除 CFW 目录扩展属性（xattr -cr）", isOn: $viewModel.stripExtendedAttributes)

            HStack {
                Button {
                    viewModel.runStandaloneCleanup()
                } label: {
                    Label("立即清理 ._* 与 .DS_Store", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.selectedVolume == nil || viewModel.isBusy)

                if let vol = viewModel.selectedVolume, !vol.isCustomFolder {
                    Button {
                        viewModel.ejectSelectedVolume()
                    } label: {
                        Label("安全推出 SD 卡", systemImage: "eject")
                    }
                    .disabled(viewModel.isBusy)
                }
            }

            if let success = viewModel.lastSuccessMessage {
                Label(success, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            }
        }
    }

    @ViewBuilder
    private var archiveBitGuideSection: some View {
        Section("为什么更新后偶尔还需要 Hekate 修复 Archive Bit？") {
            VStack(alignment: .leading, spacing: 8) {
                Text("macOS 往 FAT32 / exFAT 分区写文件时，系统底层有时会改变文件夹的 Archive Bit（归档位）标志。而 Switch 的 Horizon OS 与大气层依靠这个标志区分普通目录和拆分数据文件夹。")
                    .font(.callout)
                Text("1. 将 SD 卡插回 Switch 并引导进入 Hekate\n2. 点击上方 Tools\n3. 点击右下角 Arch bit • RCM • Touch\n4. 点击 Fix Archive Bit 并等待修复完成")
                    .font(.callout.monospaced())
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.secondary.opacity(0.08))
                    )
            }
            .padding(.vertical, 4)
        }
    }
}

private struct CrashReportDetailSheet: View {
    let report: CrashReportItem
    let onDisable: () -> Void
    let onRemove: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(report.moduleName)
                .font(.title3.bold())
            Text("\(report.fileName) · Program ID: \(report.programID ?? "未知")")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            Text(report.diagnosis)
                .font(.callout)
            Text("建议：\(report.suggestion)")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                Text(report.rawExcerpt)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            .frame(height: 240)

            HStack {
                Button("关闭", role: .cancel, action: onClose)
                Spacer()
                if report.moduleFolderExists && !report.isSystemTitle {
                    Button("禁用该模块", action: onDisable)
                    Button("移除该模块", role: .destructive, action: onRemove)
                }
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

private struct MCPServerDetailView: View {
    @ObservedObject var viewModel: AppViewModel

    private let mcpToolsSummary: [(name: String, desc: String)] = [
        ("list_sd_volumes", "扫描已挂载的 Switch SD 卡 / FAT 卷"),
        ("inspect_sd_card", "检查 SD 卡根目录结构与保留策略"),
        ("clean_sd_mac_junk", "清理 ._*、.DS_Store 与扩展属性"),
        ("eject_sd_volume", "刷新缓存并安全推出 SD 卡"),
        ("diagnose_crash_reports", "扫描解析 Crash / Fatal 报告与冲突模块"),
        ("disable_crash_module", "禁用或移除导致崩溃的 contents 模块"),
        ("list_snapshots / create_snapshot / restore_snapshot", "列出、创建与一键回滚系统快照"),
        ("list_pack_sources", "列出内置及自定义大气层整合包源"),
        ("search_switch_themes", "搜索 Themezer / CHROMA 主题与缩略图"),
        ("install_switch_theme", "下载主题并无污染安装到 SD 卡 /themes/"),
        ("install_nxthemes_installer", "部署 NXThemesInstaller.nro 到 /switch/"),
        ("update_atmosphere_from_local", "从本地整合包无污染更新大气层"),
        ("mtp_connect_and_list / mtp_upload_files", "通过 USB 连接 Switch DBI MTP 列目录与上传")
    ]

    var body: some View {
        Form {
            Section("MCP Server 运行状态（stdio JSON-RPC 2.0）") {
                LabeledContent("可执行文件路径") {
                    Text(viewModel.mcpExecutablePath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }

                LabeledContent("就绪状态") {
                    if viewModel.mcpServerExists {
                        BadgePill(text: "已内置就绪", color: .green)
                    } else {
                        BadgePill(text: "未打包（请运行 build_app.sh）", color: .orange)
                    }
                }

                HStack(spacing: 10) {
                    Button("复制 MCP 配置 JSON") {
                        viewModel.copyMCPConfigToPasteboard()
                    }
                    .buttonStyle(.borderedProminent)

                    if viewModel.isVerifyingMCP {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("运行握手与工具自检") {
                            viewModel.verifyMCPServer()
                        }
                        .disabled(!viewModel.mcpServerExists)
                    }
                }

                if let output = viewModel.mcpVerificationOutput {
                    Label(output, systemImage: "info.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.blue)
                }
            }

            Section("客户端接入配置示例（Claude Desktop / Antigravity / Cursor / Cherry Studio）") {
                Text(viewModel.mcpConfigSnippetJSON)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            }

            Section("已暴露给大模型的能力清单（共 16 个 MCP 工具）") {
                ForEach(mcpToolsSummary, id: \.name) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.callout.monospaced().weight(.medium))
                        Text(item.desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("MCP 服务")
    }
}

private struct MtpTransferDetailView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            connectionAndStorageHeader
            Divider()

            if viewModel.mtpDevice == nil {
                notConnectedPlaceholder
            } else {
                finderToolbarAndBreadcrumbs
                Divider()
                finderTableArea
                Divider()
                finderBottomStatusAndQueue
            }
        }
        .navigationTitle("DBI / MTP 文件管理")
    }

    @ViewBuilder
    private var connectionAndStorageHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: viewModel.mtpDevice != nil ? "cable.connector.horizontal" : "cable.connector.slash")
                    .font(.title2)
                    .foregroundStyle(viewModel.mtpDevice != nil ? .green : .secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.mtpDevice?.displayTitle ?? "未连接 MTP 设备")
                        .font(.headline)
                    Text(viewModel.mtpStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if viewModel.mtpDevice != nil {
                    Picker("存储分区", selection: Binding(
                        get: { viewModel.selectedMtpStorageID ?? viewModel.mtpStorages.first?.id ?? 0 },
                        set: { viewModel.selectMtpStorage(id: $0) }
                    )) {
                        ForEach(viewModel.mtpStorages) { storage in
                            Text(storageLabel(storage)).tag(storage.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }

                if viewModel.isMtpConnecting {
                    ProgressView().controlSize(.small)
                } else if viewModel.mtpDevice != nil {
                    Button("断开并释放 USB") {
                        viewModel.disconnectMtp()
                    }
                    .disabled(viewModel.isMtpTransferring)
                } else {
                    Button("连接 Switch / MTP") {
                        viewModel.connectMtp()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            HStack(spacing: 8) {
                if viewModel.usbConflicts.isEmpty {
                    Label("USB 接口空闲（未发现 PTPCamera / 网盘占用）", systemImage: "checkmark.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Label(
                        "占用 USB 进程：\(viewModel.usbConflicts.map(\.displayName).joined(separator: "、"))",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                Spacer()

                if let activeStorage = viewModel.selectedMtpStorage, activeStorage.isDBIVirtualInstallStorage {
                    Label("DBI 虚拟安装区（支持 >4GB 流式安装，已屏蔽隐藏文件）", systemImage: "bolt.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }

                Button("检测占用") {
                    Task { await viewModel.scanUSBConflicts() }
                }
                .font(.caption)

                if !viewModel.usbConflicts.isEmpty {
                    Button("一键释放占用") {
                        viewModel.releaseUSBConflicts()
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private var notConnectedPlaceholder: some View {
        VStack(spacing: 14) {
            ContentUnavailableView {
                Label("尚未连接 Switch DBI / MTP", systemImage: "cable.connector")
            } description: {
                Text("1. 在 Switch 上打开 DBI → Run MTP responder\n2. 使用数据线直连 Mac\n3. 点击右上角「连接 Switch / MTP」，即可像访达一样全选、拖拽上传或批量删除")
            } actions: {
                Button("连接 Switch / MTP") {
                    viewModel.connectMtp()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            if !viewModel.mtpQueue.isEmpty {
                Divider()
                transferQueueList
                    .frame(height: 160)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var finderToolbarAndBreadcrumbs: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    viewModel.navigateMtpUp()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(viewModel.mtpCurrentPath == "/" || viewModel.isMtpListing)
                .help("返回上一级目录")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(viewModel.mtpBreadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Button(crumb.title) {
                                viewModel.navigateMtpToPath(crumb.path)
                            }
                            .buttonStyle(.plain)
                            .font(idx == viewModel.mtpBreadcrumbs.count - 1 ? .callout.weight(.semibold) : .callout)
                            .foregroundStyle(idx == viewModel.mtpBreadcrumbs.count - 1 ? Color.primary : Color.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.secondary.opacity(0.08))
                            )
                        }
                    }
                }

                Spacer()

                TextField("筛选当前目录...", text: $viewModel.mtpSearchQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)

                if viewModel.isMtpListing {
                    ProgressView().controlSize(.small)
                }

                Button {
                    Task { await viewModel.refreshMtpDirectory() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新目录 (⌘R)")
            }

            HStack(spacing: 8) {
                Button {
                    viewModel.selectAllMtpEntries()
                } label: {
                    Label("全选", systemImage: "checkmark.circle")
                }
                .disabled(viewModel.filteredSortedMtpEntries.isEmpty)
                .help("全选当前目录文件 (⌘A)")

                if !viewModel.selectedMtpEntryIDs.isEmpty {
                    Button("取消选择") {
                        viewModel.deselectAllMtpEntries()
                    }
                }

                Button {
                    viewModel.showNewMtpFolderSheet = true
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                .disabled(viewModel.isMtpTransferring || (viewModel.selectedMtpStorage?.isDBIVirtualInstallStorage ?? false))
                .help("新建文件夹 (⇧⌘N)")

                Spacer()

                Button {
                    viewModel.chooseLocalFilesForMtpUpload()
                } label: {
                    Label("导入 / 上传...", systemImage: "arrow.up.doc")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    viewModel.downloadSelectedMtpEntries()
                } label: {
                    Label("下载选中", systemImage: "arrow.down.doc")
                }
                .disabled(viewModel.selectedMtpEntryIDs.isEmpty)

                Button(role: .destructive) {
                    viewModel.requestDeleteSelectedMtpEntries()
                } label: {
                    Label("删除选中", systemImage: "trash")
                }
                .disabled(viewModel.selectedMtpEntryIDs.isEmpty || viewModel.isMtpTransferring)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var finderTableArea: some View {
        ZStack {
            Table(
                viewModel.filteredSortedMtpEntries,
                selection: $viewModel.selectedMtpEntryIDs,
                sortOrder: $viewModel.mtpSortOrder
            ) {
                TableColumn("名称", value: \.name) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.isDir ? "folder.fill" : "doc.fill")
                            .foregroundStyle(entry.isDir ? Color.accentColor : Color.secondary)
                            .frame(width: 16)
                        Text(entry.name)
                            .lineLimit(1)
                    }
                }
                .width(min: 220, ideal: 340)

                TableColumn("大小", value: \.size) { entry in
                    Text(entry.isDir ? "--" : formatBytes(entry.size))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(min: 80, ideal: 110)

                TableColumn("类型", value: \.fileExtension) { entry in
                    Text(entry.fileExtension.isEmpty ? "文件" : entry.fileExtension)
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 90)

                TableColumn("修改日期", value: \.modTime) { entry in
                    Text(formatMtpDate(entry.modTime))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(min: 130, ideal: 160)
            }
            .contextMenu(forSelectionType: MtpFileEntry.ID.self) { selectedIDs in
                let targets = viewModel.mtpEntries.filter { selectedIDs.contains($0.id) }
                if targets.count == 1, let single = targets.first, single.isDir {
                    Button("打开文件夹") {
                        viewModel.navigateMtp(to: single)
                    }
                    Divider()
                }
                if !targets.isEmpty {
                    Button("下载到 Mac（\(targets.count) 项）") {
                        viewModel.downloadMtpEntries(targets)
                    }
                    if targets.count == 1, let single = targets.first {
                        Button("重命名...") {
                            viewModel.renameTargetEntry = single
                        }
                    }
                    Divider()
                    Button("删除选中（\(targets.count) 项）", role: .destructive) {
                        viewModel.requestDeleteMtpEntries(targets)
                    }
                } else {
                    Button("全选 (⌘A)") {
                        viewModel.selectAllMtpEntries()
                    }
                    Button("新建文件夹") {
                        viewModel.showNewMtpFolderSheet = true
                    }
                    .disabled(viewModel.selectedMtpStorage?.isDBIVirtualInstallStorage ?? false)
                    Button("导入 / 上传文件到这里...") {
                        viewModel.chooseLocalFilesForMtpUpload()
                    }
                    Button("刷新目录") {
                        Task { await viewModel.refreshMtpDirectory() }
                    }
                }
            } primaryAction: { selectedIDs in
                if selectedIDs.count == 1,
                   let id = selectedIDs.first,
                   let entry = viewModel.mtpEntries.first(where: { $0.id == id }) {
                    if entry.isDir {
                        viewModel.navigateMtp(to: entry)
                    } else {
                        viewModel.downloadMtpEntries([entry])
                    }
                }
            }

            if viewModel.filteredSortedMtpEntries.isEmpty && !viewModel.isMtpListing {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.up.to.line.circle")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                    Text(viewModel.mtpSearchQuery.isEmpty ? "目录为空，可直接拖拽多个文件或文件夹到此处上传" : "没有匹配「\(viewModel.mtpSearchQuery)」的项目")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .allowsHitTesting(false)
            }

            if viewModel.mtpDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [6]))
                    .background(Color.accentColor.opacity(0.08))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $viewModel.mtpDropTargeted) { providers in
            var collected: [URL] = []
            let group = DispatchGroup()
            for provider in providers {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        collected.append(url)
                    }
                }
            }
            group.notify(queue: .main) {
                if !collected.isEmpty {
                    viewModel.enqueueMtpUploads(urls: collected)
                }
            }
            return true
        }
    }

    @ViewBuilder
    private var finderBottomStatusAndQueue: some View {
        VStack(spacing: 0) {
            if let prog = viewModel.mtpActiveProgress {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(prog.fileName.isEmpty ? "正在执行..." : prog.fileName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        if prog.speedMBps > 0 {
                            Text(String(format: "%.1f%% · %.1f MB/s", prog.percent, prog.speedMBps))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        } else {
                            Text(String(format: "%.1f%%", prog.percent))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    ProgressView(value: min(100, max(0, prog.percent)), total: 100)
                    HStack {
                        Text("进度 \(prog.filesSent)/\(max(prog.filesSent, prog.totalFiles)) · \(formatBytes(prog.sentBytes)) / \(formatBytes(prog.totalBytes))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消任务（安全重置 DBI）", role: .destructive) {
                            viewModel.cancelActiveMtpTransfer()
                        }
                        .font(.caption)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                Divider()
            }

            HStack {
                Text("共 \(viewModel.filteredSortedMtpEntries.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !viewModel.selectedMtpEntryIDs.isEmpty {
                    Text("· 已选 \(viewModel.selectedMtpEntryIDs.count) 项（文件共 \(formatBytes(viewModel.selectedMtpTotalBytes))）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("支持 ⌘A 全选 · Shift 连选 · ⌘ 多选 · 双击进入/下载 · 直接拖拽批量上传")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.bar)

            if !viewModel.mtpQueue.isEmpty {
                Divider()
                transferQueueList
                    .frame(height: 110)
            }
        }
    }

    @ViewBuilder
    private var transferQueueList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("批量任务队列（\(viewModel.mtpQueue.count)）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("清除已结束") {
                    viewModel.clearFinishedMtpTasks()
                }
                .font(.caption)
                .buttonStyle(.link)
                .disabled(viewModel.isMtpTransferring)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)

            List(viewModel.mtpQueue) { item in
                HStack(spacing: 8) {
                    BadgePill(
                        text: item.kind.rawValue,
                        color: badgeColor(for: item.kind)
                    )
                    Text(item.title)
                        .font(.caption)
                        .lineLimit(1)
                    if let err = item.errorMessage {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(item.status.rawValue)
                        .font(.caption2)
                        .foregroundStyle(statusColor(for: item.status))
                }
            }
            .listStyle(.plain)
        }
    }

    private func storageLabel(_ storage: MtpStorageItem) -> String {
        if storage.maxCapacity > 0 {
            return "\(storage.displayName)（可用 \(formatBytes(Int64(storage.freeSpaceInBytes)))）"
        }
        return storage.displayName
    }

    private func badgeColor(for kind: MtpTransferKind) -> Color {
        switch kind {
        case .upload: return .blue
        case .download: return .purple
        case .delete: return .red
        }
    }

    private func statusColor(for status: MtpTransferTaskItem.Status) -> Color {
        switch status {
        case .pending: return .secondary
        case .running: return .blue
        case .completed: return .green
        case .cancelled: return .orange
        case .failed: return .red
        }
    }

    private func formatMtpDate(_ raw: String) -> String {
        guard !raw.isEmpty else { return "--" }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd HH:mm"
            return fmt.string(from: date)
        }
        return raw
    }
}

private final class TextInputDraft: ObservableObject {
    @Published var text: String
    init(initialValue: String) {
        self.text = initialValue
    }
}

private struct TextInputSheet: View {
    let title: String
    let label: String
    let confirmTitle: String
    let onConfirm: (String) -> Void
    let onCancel: () -> Void
    @ObservedObject private var draft: TextInputDraft

    init(
        title: String,
        label: String,
        initialValue: String,
        confirmTitle: String,
        onConfirm: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.label = label
        self.confirmTitle = confirmTitle
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        self.draft = TextInputDraft(initialValue: initialValue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.bold())
            TextField(label, text: $draft.text)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消", role: .cancel, action: onCancel)
                Button(confirmTitle) {
                    onConfirm(draft.text)
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

private final class AddSourceDraft: ObservableObject {
    @Published var name = ""
    @Published var description = ""
    @Published var languageTag = "中文"
    @Published var kind: PackSourceKind = .githubRelease
    @Published var repoInput = ""
    @Published var assetKeyword = ""
    @Published var directURL = ""
    @Published var homepageURL = ""
    @Published var includePreReleases = true

    var parsedOwnerRepo: (owner: String, repo: String)? {
        let trimmed = repoInput.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://github.com/", with: "")
            .replacingOccurrences(of: "http://github.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = trimmed.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        return (parts[0], parts[1])
    }

    var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch kind {
        case .githubRelease:
            return parsedOwnerRepo != nil
        case .directArchiveURL:
            let trimmed = directURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return URL(string: trimmed) != nil && !trimmed.isEmpty
        }
    }

    func buildDefinition() -> PackSourceDefinition {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = trimmedName
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        let id = "custom-\(slug.isEmpty ? "pack" : slug)-\(Int(Date().timeIntervalSince1970))"

        switch kind {
        case .githubRelease:
            let pair = parsedOwnerRepo!
            let defaultHome = "https://github.com/\(pair.owner)/\(pair.repo)"
            let home = homepageURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return PackSourceDefinition(
                id: id,
                name: trimmedName,
                description: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "自定义 GitHub 整合包（\(pair.owner)/\(pair.repo)）"
                    : description.trimmingCharacters(in: .whitespacesAndNewlines),
                languageTag: languageTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义" : languageTag,
                kind: .githubRelease,
                owner: pair.owner,
                repo: pair.repo,
                assetKeyword: assetKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : assetKeyword.trimmingCharacters(in: .whitespacesAndNewlines),
                directURL: nil,
                homepageURL: home.isEmpty ? defaultHome : home,
                includePreReleases: includePreReleases,
                isBuiltIn: false
            )
        case .directArchiveURL:
            let urlText = directURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let home = homepageURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return PackSourceDefinition(
                id: id,
                name: trimmedName,
                description: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "自定义直链整合包"
                    : description.trimmingCharacters(in: .whitespacesAndNewlines),
                languageTag: languageTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义" : languageTag,
                kind: .directArchiveURL,
                owner: nil,
                repo: nil,
                assetKeyword: nil,
                directURL: urlText,
                homepageURL: home.isEmpty ? nil : home,
                includePreReleases: false,
                isBuiltIn: false
            )
        }
    }
}

private struct AddPackSourceSheet: View {
    @ObservedObject private var draft = AddSourceDraft()
    let onSave: (PackSourceDefinition) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新增整合包来源")
                .font(.title3.bold())

            Form {
                TextField("来源名称", text: $draft.name, prompt: Text("例如：我的中文整合包"))
                TextField("简要说明（可选）", text: $draft.description, prompt: Text("例如：含中文 Hekate + DBI"))
                TextField("语言标签", text: $draft.languageTag, prompt: Text("中文 / 英文"))

                Picker("来源类型", selection: $draft.kind) {
                    ForEach(PackSourceKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                if draft.kind == .githubRelease {
                    TextField(
                        "GitHub 仓库（owner/repo 或完整网址）",
                        text: $draft.repoInput,
                        prompt: Text("例如：rumla3434/Atmosphere-Stable")
                    )
                    TextField(
                        "附件关键字过滤（可选）",
                        text: $draft.assetKeyword,
                        prompt: Text("留空自动识别 .zip / .7z，也可填 .zip 或 ldn_mitm")
                    )
                    Toggle("包含 Pre-release 预发布版", isOn: $draft.includePreReleases)
                } else {
                    TextField(
                        "压缩包直链（.zip / .7z）",
                        text: $draft.directURL,
                        prompt: Text("https://example.com/switch-pack.zip")
                    )
                }

                TextField("主页链接（可选）", text: $draft.homepageURL, prompt: Text("https://..."))
            }
            .formStyle(.grouped)
            .frame(height: 360)

            HStack {
                Spacer()
                Button("取消", role: .cancel, action: onCancel)
                Button("保存来源") {
                    onSave(draft.buildDefinition())
                }
                .buttonStyle(.borderedProminent)
                .disabled(!draft.isValid)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

private struct SourceGuideSheet: View {
    let configPath: String
    let guideText: String
    let onOpenConfig: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("如何自行新增整合包来源", systemImage: "doc.text.fill")
                    .font(.title3.bold())
                Spacer()
                Button("在访达中定位 sources.json", action: onOpenConfig)
            }

            Text("配置文件位置：\(configPath)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            ScrollView {
                Text(guideText)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))
            )
            .frame(height: 340)

            HStack {
                Spacer()
                Button("关闭", action: onClose)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 600)
    }
}

private struct LogsDetailView: View {
    @ObservedObject var viewModel: AppViewModel
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("共 \(viewModel.logs.count) 条记录")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("复制全部") {
                    viewModel.copyLogsToPasteboard()
                }
                Button("清空") {
                    viewModel.clearLogs()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if viewModel.logs.isEmpty {
                ContentUnavailableView("暂无操作日志", systemImage: "doc.text")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.logs) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Text(Self.timeFormatter.string(from: entry.timestamp))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)

                        Circle()
                            .fill(color(for: entry.level))
                            .frame(width: 8, height: 8)
                            .padding(.top, 5)

                        Text(entry.message)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("操作日志")
    }

    private func color(for level: LogEntry.Level) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}

private struct UpdatePlanConfirmationSheet: View {
    let plan: UpdatePlan
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.title)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("确认本次更新计划")
                        .font(.title3.bold())
                    Text("目标：\(plan.targetVolume.name)（\(plan.targetVolume.url.path)）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PlanGroupBox(
                        title: "锁定保留的目录/文件（不动）",
                        items: plan.itemsToPreserve,
                        emptyText: "无",
                        color: .green
                    )

                    if !plan.preservedSubConfigs.isEmpty {
                        PlanGroupBox(
                            title: "额外备份并恢复的子配置",
                            items: plan.preservedSubConfigs,
                            emptyText: "无",
                            color: .blue
                        )
                    }

                    PlanGroupBox(
                        title: "即将清理的旧文件/目录",
                        items: plan.itemsToDelete,
                        emptyText: "无旧文件需要删除",
                        color: .red
                    )

                    PlanGroupBox(
                        title: "即将写入的新整合包内容",
                        items: plan.itemsToInstall,
                        emptyText: "无",
                        color: .accentColor
                    )
                }
            }
            .frame(maxHeight: 320)

            HStack {
                Spacer()
                Button("取消", role: .cancel, action: onCancel)
                    .keyboardShortcut(.escape)
                Button("确认并开始更新", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

private struct PlanGroupBox: View {
    let title: String
    let items: [String]
    let emptyText: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(color)

            if items.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(items.joined(separator: "、"))
                    .font(.callout)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.08))
        )
    }
}

private struct BadgePill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }
}

private func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}

private func formatDate(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.string(from: date)
}
