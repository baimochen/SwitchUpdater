import Foundation

public struct CrashReportItem: Identifiable, Hashable, Sendable {
    public enum Severity: String, Sendable {
        case high = "高风险"
        case medium = "注意"
        case info = "提示"
    }

    public let id: String
    public let fileName: String
    public let filePath: String
    public let reportKind: String
    public let timestamp: Date
    public let atmosphereVersion: String?
    public let firmwareVersion: String?
    public let programID: String?
    public let errorDesc: String?
    public let moduleName: String
    public let moduleFolderExists: Bool
    public let moduleBootFlagActive: Bool
    public let isSystemTitle: Bool
    public let diagnosis: String
    public let suggestion: String
    public let severity: Severity
    public let rawExcerpt: String

    public init(
        id: String,
        fileName: String,
        filePath: String,
        reportKind: String,
        timestamp: Date,
        atmosphereVersion: String?,
        firmwareVersion: String?,
        programID: String?,
        errorDesc: String?,
        moduleName: String,
        moduleFolderExists: Bool,
        moduleBootFlagActive: Bool,
        isSystemTitle: Bool,
        diagnosis: String,
        suggestion: String,
        severity: Severity,
        rawExcerpt: String
    ) {
        self.id = id
        self.fileName = fileName
        self.filePath = filePath
        self.reportKind = reportKind
        self.timestamp = timestamp
        self.atmosphereVersion = atmosphereVersion
        self.firmwareVersion = firmwareVersion
        self.programID = programID
        self.errorDesc = errorDesc
        self.moduleName = moduleName
        self.moduleFolderExists = moduleFolderExists
        self.moduleBootFlagActive = moduleBootFlagActive
        self.isSystemTitle = isSystemTitle
        self.diagnosis = diagnosis
        self.suggestion = suggestion
        self.severity = severity
        self.rawExcerpt = rawExcerpt
    }
}

public struct CrashScanResult: Sendable {
    public let reports: [CrashReportItem]
    public let erptReportCount: Int

    public init(reports: [CrashReportItem], erptReportCount: Int) {
        self.reports = reports
        self.erptReportCount = erptReportCount
    }
}

public struct CrashReportService: Sendable {
    private struct KnownProgramHint {
        let name: String
        let isSystemTitle: Bool
        let diagnosis: String
        let suggestion: String
        let severity: CrashReportItem.Severity
    }

    private static let knownPrograms: [String: KnownProgramHint] = [
        "0100000000001000": KnownProgramHint(
            name: "qlaunch（Switch 主界面 / 桌面主题目标）",
            isSystemTitle: false, // contents/0100000000001000 on SD is exclusively custom themes/patches
            diagnosis: "最常见原因是旧版自定义桌面主题（NXThemes）与当前系统固件版本不兼容。",
            suggestion: "建议立即移除 SD 卡 /atmosphere/contents/0100000000001000 文件夹（或在 Hekate 中删除主题），即可恢复正常开机。",
            severity: .high
        ),
        "0100000000001007": KnownProgramHint(
            name: "playerSelect（用户选择界面 / 主题补丁）",
            isSystemTitle: false,
            diagnosis: "多为选人界面自定义主题补丁与当前系统不兼容所致。",
            suggestion: "建议移除 SD 卡 /atmosphere/contents/0100000000001007 或重装最新主题。",
            severity: .high
        ),
        "0100000000001013": KnownProgramHint(
            name: "Set（系统设置界面 / 主题补丁）",
            isSystemTitle: false,
            diagnosis: "常见于系统设置页面主题布局与当前系统版本冲突。",
            suggestion: "建议移除 SD 卡 /atmosphere/contents/0100000000001013 目录。",
            severity: .high
        ),
        "0100000000000005": KnownProgramHint(
            name: "fs（文件系统服务）",
            isSystemTitle: true,
            diagnosis: "可能由 SD 卡读取异常、Mac 隐藏垃圾文件/Archive Bit 错乱、或签名补丁不匹配引起。",
            suggestion: "先运行「清理 Mac 隐藏垃圾」，并进 Hekate 执行 Fix Archive Bit；若升级了系统请更新最新签名补丁/大气层。",
            severity: .high
        ),
        "010000000000bd00": KnownProgramHint(
            name: "MissionControl（第三方蓝牙手柄插件）",
            isSystemTitle: false,
            diagnosis: "升级Switch系统版本后，旧版 MissionControl 常会在开机或连手柄时触发崩溃。",
            suggestion: "可先一键禁用该模块测试开机，随后更新与新系统匹配的最新版 MissionControl。",
            severity: .high
        ),
        "420000000007e51a": KnownProgramHint(
            name: "nx-ovlloader（Tesla 特斯拉 / Ultrahand 悬浮菜单加载器）",
            isSystemTitle: false,
            diagnosis: "旧版悬浮菜单加载器或其下挂载的 .ovl 插件与新系统不兼容。",
            suggestion: "先禁用该模块恢复开机，再更新最新版 Ultrahand / nx-ovlloader。",
            severity: .high
        ),
        "420000000000000b": KnownProgramHint(
            name: "sys-con（USB 有线第三方手柄插件）",
            isSystemTitle: false,
            diagnosis: "sys-con 插件与当前大气层或系统版本冲突。",
            suggestion: "可先禁用该模块确认能否正常进入系统。",
            severity: .medium
        ),
        "4200000000000010": KnownProgramHint(
            name: "ldn_mitm（局域网联机插件）",
            isSystemTitle: false,
            diagnosis: "ldn_mitm 插件版本与当前系统/游戏冲突。",
            suggestion: "可先禁用该模块测试，或在升级系统前关闭 ldn_mitm。",
            severity: .medium
        ),
        "00ff0000636c6bff": KnownProgramHint(
            name: "sys-clk（超频系统模块）",
            isSystemTitle: false,
            diagnosis: "超频模块异常或配置文件冲突导致后台崩溃。",
            suggestion: "建议先禁用 sys-clk 测试稳定性。",
            severity: .medium
        ),
        "00ff747765616bff": KnownProgramHint(
            name: "sys-tune（后台音乐播放插件）",
            isSystemTitle: false,
            diagnosis: "后台音频插件占用资源或与系统版本不兼容。",
            suggestion: "可先禁用该模块。",
            severity: .medium
        ),
        "0000000000534c56": KnownProgramHint(
            name: "ReverseNX-RT / SaltyNX（画质帧数切换模块）",
            isSystemTitle: false,
            diagnosis: "SaltyNX / ReverseNX 模块与特定游戏或系统固件不兼容。",
            suggestion: "可先禁用该模块确认问题是否消失。",
            severity: .medium
        ),
        "010000000000000d": KnownProgramHint(
            name: "hid（系统输入服务）",
            isSystemTitle: true,
            diagnosis: "系统输入服务异常，常见于旧版手柄/键值映射插件或系统模块冲突。",
            suggestion: "检查并暂时禁用 MissionControl、sys-con 等外设相关后台模块。",
            severity: .high
        )
    ]

    private let sdService = SDCardService()

    public init() {}

    public func scanCrashReports(at volumeURL: URL) throws -> CrashScanResult {
        try sdService.validateSafeTarget(volumeURL)
        let fm = FileManager.default

        let targets: [(folder: String, kind: String)] = [
            ("atmosphere/crash_reports", "Crash Report"),
            ("atmosphere/fatal_reports", "Fatal Report")
        ]

        var items: [CrashReportItem] = []

        for target in targets {
            let dirURL = volumeURL.appendingPathComponent(target.folder, isDirectory: true)
            guard fm.fileExists(atPath: dirURL.path) else { continue }
            let files = (try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for fileURL in files {
                let name = fileURL.lastPathComponent
                let lower = name.lowercased()
                guard lower.hasSuffix(".log") || lower.hasSuffix(".txt") else { continue }
                guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

                let mtime = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let parsed = parseReport(
                    content: content,
                    fileURL: fileURL,
                    reportKind: target.kind,
                    mtime: mtime,
                    volumeURL: volumeURL
                )
                items.append(parsed)
            }
        }

        let erptDir = volumeURL.appendingPathComponent("atmosphere/erpt_reports", isDirectory: true)
        let erptCount = ((try? fm.contentsOfDirectory(atPath: erptDir.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .count

        items.sort { $0.timestamp > $1.timestamp }
        return CrashScanResult(reports: items, erptReportCount: erptCount)
    }

    public func disableModule(programID: String, at volumeURL: URL) throws {
        try sdService.validateSafeTarget(volumeURL)
        let cleanID = programID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanID.isEmpty else { return }

        let fm = FileManager.default
        let moduleDir = volumeURL.appendingPathComponent("atmosphere/contents/\(cleanID)", isDirectory: true)
        let bootFlag = moduleDir.appendingPathComponent("flags/boot2.flag")
        let disabledFlag = moduleDir.appendingPathComponent("flags/boot2.flag.disabled")

        if fm.fileExists(atPath: bootFlag.path) {
            if fm.fileExists(atPath: disabledFlag.path) {
                try fm.removeItem(at: disabledFlag)
            }
            try fm.moveItem(at: bootFlag, to: disabledFlag)
            return
        }

        // For theme/exefs patches without boot2.flag (like 0100000000001000), move to contents_disabled/
        if fm.fileExists(atPath: moduleDir.path) {
            let disabledRoot = volumeURL.appendingPathComponent("atmosphere/contents_disabled", isDirectory: true)
            try fm.createDirectory(at: disabledRoot, withIntermediateDirectories: true)
            let dest = disabledRoot.appendingPathComponent(cleanID, isDirectory: true)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: moduleDir, to: dest)
        }
    }

    public func removeModule(programID: String, at volumeURL: URL) throws {
        try sdService.validateSafeTarget(volumeURL)
        let cleanID = programID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanID.isEmpty else { return }

        let fm = FileManager.default
        let moduleDir = volumeURL.appendingPathComponent("atmosphere/contents/\(cleanID)", isDirectory: true)
        if fm.fileExists(atPath: moduleDir.path) {
            try fm.removeItem(at: moduleDir)
        }
    }

    public func clearAllReports(at volumeURL: URL) throws -> Int {
        try sdService.validateSafeTarget(volumeURL)
        let fm = FileManager.default
        var removed = 0
        for rel in ["atmosphere/crash_reports", "atmosphere/fatal_reports"] {
            let dir = volumeURL.appendingPathComponent(rel, isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where !file.lastPathComponent.hasPrefix(".") {
                if (try? fm.removeItem(at: file)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }

    private func parseReport(
        content: String,
        fileURL: URL,
        reportKind: String,
        mtime: Date,
        volumeURL: URL
    ) -> CrashReportItem {
        let lines = content.components(separatedBy: .newlines)
        let atmosphereVer = extractValue(from: lines, prefixes: ["Atmosphère:", "Atmosphere:"])
        let firmwareVer = extractValue(from: lines, prefixes: ["Firmware:"])
        let rawProgramID = extractValue(from: lines, prefixes: ["Program ID:", "Title ID:"])?
            .lowercased()
            .replacingOccurrences(of: "0x", with: "")
            .trimmingCharacters(in: .whitespaces)
        let errorDesc = extractValue(from: lines, prefixes: ["Error Desc:", "Exception Info:"])

        let fm = FileManager.default
        var moduleFolderExists = false
        var bootFlagActive = false
        var toolboxName: String?

        if let pid = rawProgramID, !pid.isEmpty {
            let modDir = volumeURL.appendingPathComponent("atmosphere/contents/\(pid)", isDirectory: true)
            moduleFolderExists = fm.fileExists(atPath: modDir.path)
            bootFlagActive = fm.fileExists(atPath: modDir.appendingPathComponent("flags/boot2.flag").path)

            let toolboxURL = modDir.appendingPathComponent("toolbox.json")
            if let data = try? Data(contentsOf: toolboxURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let name = json["name"] as? String {
                toolboxName = name
            }
        }

        let known = rawProgramID.flatMap { Self.knownPrograms[$0] }
        let moduleName = toolboxName ?? known?.name ?? (rawProgramID.map { "模块 \($0)" } ?? "未知模块")
        let isSystemTitle = known?.isSystemTitle ?? false

        let diagnosis: String
        let suggestion: String
        let severity: CrashReportItem.Severity

        if let known {
            diagnosis = known.diagnosis
            suggestion = known.suggestion
            severity = known.severity
        } else if let toolboxName {
            diagnosis = "检测到插件「\(toolboxName)」发生崩溃（\(errorDesc ?? "异常中止")）。"
            suggestion = moduleFolderExists ? "建议先在下方禁用或移除该插件模块后重试开机。" : "该模块当前已不在 contents 目录中，可能已在之前被移除。"
            severity = moduleFolderExists ? .high : .info
        } else if let pid = rawProgramID, pid.hasPrefix("0100") && moduleFolderExists {
            diagnosis = "程序 \(pid) 崩溃，且 SD 卡存在对应的 /atmosphere/contents/\(pid) 覆盖目录（可能是 MOD、金手指或兼容补丁导致）。"
            suggestion = "可尝试暂时禁用该目录测试是否恢复正常。"
            severity = .medium
        } else {
            diagnosis = "系统记录到崩溃（\(errorDesc ?? "未标注错误描述")）。"
            suggestion = "若为历史旧日志，可清理后观察是否复现；若更新后持续出现，请检查新版整合包与系统固件版本是否匹配。"
            severity = .info
        }

        let excerpt = lines.prefix(24).joined(separator: "\n")

        return CrashReportItem(
            id: fileURL.path,
            fileName: fileURL.lastPathComponent,
            filePath: fileURL.path,
            reportKind: reportKind,
            timestamp: mtime,
            atmosphereVersion: atmosphereVer,
            firmwareVersion: firmwareVer,
            programID: rawProgramID,
            errorDesc: errorDesc,
            moduleName: moduleName,
            moduleFolderExists: moduleFolderExists,
            moduleBootFlagActive: bootFlagActive,
            isSystemTitle: isSystemTitle,
            diagnosis: diagnosis,
            suggestion: suggestion,
            severity: severity,
            rawExcerpt: excerpt
        )
    }

    private func extractValue(from lines: [String], prefixes: [String]) -> String? {
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for prefix in prefixes {
                if trimmed.localizedCaseInsensitiveContains(prefix),
                   let range = trimmed.range(of: prefix, options: .caseInsensitive) {
                    let val = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !val.isEmpty {
                        return val
                    }
                }
            }
        }
        return nil
    }
}
