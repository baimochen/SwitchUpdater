import Foundation
import SwitchUpdaterCore

// MARK: - MCP JSON-RPC 2.0 Stdio Server for Switch 助手

struct MCPToolDescriptor {
    let name: String
    let description: String
    let inputSchema: [String: Any]
}

@main
struct SwitchHelperMCPServer {
    private static let sdService = SDCardService()
    private static let deployService = DeploymentService()
    private static let snapshotService = SnapshotService()
    private static let crashService = CrashReportService()
    private static let packStore = PackSourceStore()
    private static let themeStore = ThemeSourceStore()
    private static let themeService = ThemeService()
    private static let prepService = PackagePreparationService()
    private static let mtpService = MtpService()

    static func main() async {
        // Read newline-delimited JSON-RPC 2.0 requests from stdin
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                writeJSON([
                    "jsonrpc": "2.0",
                    "id": NSNull(),
                    "error": ["code": -32700, "message": "Parse error"]
                ])
                continue
            }

            let method = obj["method"] as? String ?? ""
            let id = obj["id"] // nil for notifications
            let params = obj["params"] as? [String: Any] ?? [:]

            if id == nil {
                // Notification (e.g. notifications/initialized) -> no response
                continue
            }

            let response = await handleRPC(id: id!, method: method, params: params)
            writeJSON(response)
        }
    }

    private static func handleRPC(id: Any, method: String, params: [String: Any]) async -> [String: Any] {
        switch method {
        case "initialize":
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [
                        "tools": [String: Any]()
                    ],
                    "serverInfo": [
                        "name": "switch-helper-mcp",
                        "version": "1.2.0"
                    ]
                ]
            ]

        case "ping":
            return ["jsonrpc": "2.0", "id": id, "result": [String: Any]()]

        case "tools/list":
            let toolsPayload = allTools.map { tool in
                [
                    "name": tool.name,
                    "description": tool.description,
                    "inputSchema": tool.inputSchema
                ] as [String: Any]
            }
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": ["tools": toolsPayload]
            ]

        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let text = try await executeTool(name: name, args: args)
                return [
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": [
                        "content": [["type": "text", "text": text]],
                        "isError": false
                    ]
                ]
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                return [
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": [
                        "content": [["type": "text", "text": "Error: \(msg)"]],
                        "isError": true
                    ]
                ]
            }

        default:
            return [
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32601, "message": "Method not found: \(method)"]
            ]
        }
    }

    private static func executeTool(name: String, args: [String: Any]) async throws -> String {
        switch name {
        case "list_sd_volumes":
            let vols = await sdService.scanMountedVolumes()
            let list = vols.map { v in
                [
                    "name": v.name,
                    "path": v.url.path,
                    "filesystem": v.filesystem,
                    "totalBytes": v.totalCapacityBytes,
                    "availableBytes": v.availableCapacityBytes,
                    "isLikelySwitchSD": v.isLikelySwitchSD,
                    "hasEmuMMC": v.hasEmuMMC,
                    "hasNintendo": v.hasNintendo,
                    "hasAtmosphere": v.hasAtmosphere
                ] as [String: Any]
            }
            return prettyJSON(["volumes": list])

        case "inspect_sd_card":
            let path = try requiredString("volumePath", in: args)
            let url = URL(fileURLWithPath: path)
            try sdService.validateSafeTarget(url)
            let info = await sdService.inspectCustomFolder(at: url)
            let items = try sdService.scanPreserveItems(at: url)
            return prettyJSON([
                "name": info.name,
                "path": info.url.path,
                "filesystem": info.filesystem,
                "isLikelySwitchSD": info.isLikelySwitchSD,
                "items": items.map {
                    [
                        "name": $0.name,
                        "isDirectory": $0.isDirectory,
                        "isCoreProtected": $0.isCoreProtected,
                        "defaultPreserve": $0.isSelected,
                        "note": $0.note ?? ""
                    ] as [String: Any]
                }
            ])

        case "clean_sd_mac_junk":
            let path = try requiredString("volumePath", in: args)
            let stripXattr = (args["stripExtendedAttributes"] as? Bool) ?? true
            let summary = try await deployService.cleanMacJunk(
                at: URL(fileURLWithPath: path),
                stripExtendedAttributes: stripXattr
            )
            return prettyJSON([
                "removedDotUnderscoreCount": summary.removedDotUnderscoreCount,
                "removedDSStoreCount": summary.removedDSStoreCount,
                "removedSystemTrashCount": summary.removedSystemTrashCount,
                "totalRemoved": summary.totalRemoved,
                "xattrCleared": summary.xattrCleared,
                "dotCleanRan": summary.dotCleanRan
            ])

        case "eject_sd_volume":
            let path = try requiredString("volumePath", in: args)
            try await sdService.ejectVolume(at: URL(fileURLWithPath: path))
            return "已安全推出 SD 卡：\(path)"

        case "diagnose_crash_reports":
            let path = try requiredString("volumePath", in: args)
            let scan = try crashService.scanCrashReports(at: URL(fileURLWithPath: path))
            let reports = scan.reports.map { r in
                [
                    "fileName": r.fileName,
                    "reportKind": r.reportKind,
                    "atmosphereVersion": r.atmosphereVersion ?? "",
                    "firmwareVersion": r.firmwareVersion ?? "",
                    "programID": r.programID ?? "",
                    "errorDesc": r.errorDesc ?? "",
                    "moduleName": r.moduleName,
                    "moduleFolderExists": r.moduleFolderExists,
                    "moduleBootFlagActive": r.moduleBootFlagActive,
                    "severity": r.severity.rawValue,
                    "diagnosis": r.diagnosis,
                    "suggestion": r.suggestion
                ] as [String: Any]
            }
            return prettyJSON([
                "reportCount": reports.count,
                "erptReportCount": scan.erptReportCount,
                "reports": reports
            ])

        case "disable_crash_module":
            let path = try requiredString("volumePath", in: args)
            let programID = try requiredString("programID", in: args)
            let removeCompletely = (args["removeCompletely"] as? Bool) ?? false
            let url = URL(fileURLWithPath: path)
            if removeCompletely {
                try crashService.removeModule(programID: programID, at: url)
                return "已从 SD 卡移除模块：/atmosphere/contents/\(programID.lowercased())"
            } else {
                try crashService.disableModule(programID: programID, at: url)
                return "已禁用模块：\(programID.lowercased())"
            }

        case "list_snapshots":
            let list = try snapshotService.listSnapshots().map { s in
                [
                    "id": s.id,
                    "createdAt": ISO8601DateFormatter().string(from: s.createdAt),
                    "volumeName": s.volumeName,
                    "note": s.note,
                    "backedUpItems": s.backedUpItems,
                    "totalBytes": s.totalBytes
                ] as [String: Any]
            }
            return prettyJSON(["snapshots": list])

        case "create_snapshot":
            let path = try requiredString("volumePath", in: args)
            let note = (args["note"] as? String) ?? "MCP 手动快照备份"
            let url = URL(fileURLWithPath: path)
            let info = await sdService.inspectCustomFolder(at: url)
            let items = try sdService.scanPreserveItems(at: url)
                .filter { !$0.isCoreProtected }
                .map(\.name)
            let snap = try await snapshotService.createSnapshot(
                from: url,
                volumeName: info.name,
                itemsToBackup: items,
                note: note
            )
            return prettyJSON([
                "id": snap.id,
                "backedUpItems": snap.backedUpItems,
                "totalBytes": snap.totalBytes,
                "directoryPath": snap.directoryPath
            ])

        case "restore_snapshot":
            let snapshotID = try requiredString("snapshotID", in: args)
            let path = try requiredString("volumePath", in: args)
            guard let snap = try snapshotService.listSnapshots().first(where: { $0.id == snapshotID }) else {
                throw SwitchUpdaterError.missingSource("找不到快照 ID：\(snapshotID)")
            }
            let url = URL(fileURLWithPath: path)
            let summary = try await snapshotService.restoreSnapshot(
                snap,
                to: url,
                preserveTopLevelNames: ["emuMMC", "Nintendo"]
            )
            return prettyJSON([
                "restoredSnapshot": snap.id,
                "restoredItems": snap.backedUpItems,
                "cleanedMacJunk": summary?.totalRemoved ?? 0
            ])

        case "list_pack_sources":
            let sources = try packStore.loadSources().map { s in
                [
                    "id": s.id,
                    "name": s.name,
                    "languageTag": s.languageTag,
                    "kind": s.kind.rawValue,
                    "owner": s.owner ?? "",
                    "repo": s.repo ?? "",
                    "directURL": s.directURL ?? ""
                ] as [String: Any]
            }
            return prettyJSON(["sources": sources])

        case "search_switch_themes":
            let sourceID = (args["sourceID"] as? String) ?? "themezer-popular-packs"
            let query = (args["query"] as? String) ?? ""
            let limit = min(30, max(1, (args["limit"] as? Int) ?? 10))
            let sources = try themeStore.loadSources()
            let source = sources.first(where: { $0.id == sourceID }) ?? ThemeSourceStore.builtInSources[0]
            let themes = try await themeService.fetchThemes(source: source, query: query, page: 1, limit: limit)
            let payload = themes.map { t in
                [
                    "id": t.id,
                    "name": t.name,
                    "author": t.author,
                    "isPack": t.isPack,
                    "target": t.target ?? "",
                    "downloadCount": t.downloadCount,
                    "thumbnailURL": t.thumbnailURL?.absoluteString ?? "",
                    "downloadURL": t.downloadURL?.absoluteString ?? ""
                ] as [String: Any]
            }
            return prettyJSON(["themes": payload])

        case "install_switch_theme":
            let volumePath = try requiredString("volumePath", in: args)
            let downloadURLStr = try requiredString("downloadURL", in: args)
            let themeName = (args["themeName"] as? String) ?? "CustomTheme"
            guard let dlURL = URL(string: downloadURLStr) else {
                throw SwitchUpdaterError.missingSource("无效的 downloadURL")
            }
            let item = SwitchThemeItem(
                id: UUID().uuidString,
                name: themeName,
                author: "",
                description: "",
                downloadCount: 0,
                saveCount: 0,
                isPack: true,
                target: nil,
                thumbnailURL: nil,
                previewURL: nil,
                downloadURL: dlURL,
                pageURL: nil,
                subThemes: []
            )
            let dest = try await themeService.installThemeToSDCard(item, volumeURL: URL(fileURLWithPath: volumePath))
            return "主题已无污染安装到：\(dest.path)"

        case "install_nxthemes_installer":
            let volumePath = try requiredString("volumePath", in: args)
            let dest = try await themeService.installNXThemesInstallerToSDCard(volumeURL: URL(fileURLWithPath: volumePath))
            return "已安装 NXThemesInstaller.nro 到：\(dest.path)"

        case "update_atmosphere_from_local":
            let volumePath = try requiredString("volumePath", in: args)
            let packagePath = try requiredString("packagePath", in: args)
            let createSnap = (args["createSnapshot"] as? Bool) ?? true
            let extraPreserve = args["extraPreserveNames"] as? [String] ?? ["JKSV", "warmboot_mariko"]

            let volURL = URL(fileURLWithPath: volumePath)
            let pkgURL = URL(fileURLWithPath: packagePath)
            let volumeInfo = await sdService.inspectCustomFolder(at: volURL)
            let staged = try await prepService.prepareLocalPackage(from: pkgURL)
            defer { try? FileManager.default.removeItem(at: staged) }

            var preserveSet = Set(extraPreserve)
            preserveSet.formUnion(["emuMMC", "Nintendo"])
            let options = DeploymentOptions(
                preserveTopLevelNames: preserveSet,
                preserveHekateIPLConfig: false,
                preserveAtmosphereHosts: false,
                cleanJunkAfterDeploy: true,
                stripExtendedAttributes: true
            )
            let plan = try deployService.buildUpdatePlan(
                targetVolume: volumeInfo,
                stagedRootURL: staged,
                options: options
            )
            var createdSnapID: String?
            if createSnap && !plan.itemsToDelete.isEmpty {
                let snap = try await snapshotService.createSnapshot(
                    from: volURL,
                    volumeName: volumeInfo.name,
                    itemsToBackup: plan.itemsToDelete,
                    note: "MCP 更新前自动快照（\(pkgURL.lastPathComponent)）"
                )
                createdSnapID = snap.id
            }
            let summary = try await deployService.executeUpdate(plan: plan, options: options) { _, _ in }
            return prettyJSON([
                "snapshotID": createdSnapID ?? "",
                "preserved": plan.itemsToPreserve,
                "deletedOld": plan.itemsToDelete,
                "installed": plan.itemsToInstall,
                "cleanedMacJunk": summary?.totalRemoved ?? 0
            ])

        case "mtp_connect_and_list":
            let path = (args["path"] as? String) ?? "/"
            let (device, storages) = try await mtpService.connect()
            let requestedStorageID = (args["storageId"] as? NSNumber)?.uint32Value ?? storages.first?.id
            var entriesPayload: [[String: Any]] = []
            if let sid = requestedStorageID {
                let entries = try await mtpService.listDirectory(storageId: sid, path: path)
                entriesPayload = entries.map {
                    [
                        "objectId": $0.objectId,
                        "name": $0.name,
                        "fullPath": $0.fullPath,
                        "isDir": $0.isDir,
                        "size": $0.size
                    ] as [String: Any]
                }
            }
            await mtpService.disconnect()
            return prettyJSON([
                "device": device.displayTitle,
                "storages": storages.map { ["id": $0.id, "name": $0.displayName] as [String: Any] },
                "listedPath": path,
                "entries": entriesPayload
            ])

        case "mtp_upload_files":
            let storageID = (args["storageId"] as? NSNumber)?.uint32Value ?? 0
            let dest = (args["destPath"] as? String) ?? "/"
            let sources = args["localPaths"] as? [String] ?? []
            guard storageID > 0, !sources.isEmpty else {
                throw SwitchUpdaterError.missingSource("需要提供 storageId 和 localPaths")
            }
            let (_, storages) = try await mtpService.connect()
            let isVirtual = storages.first(where: { $0.id == storageID })?.isDBIVirtualInstallStorage ?? false
            try await mtpService.upload(
                storageId: storageID,
                sources: sources,
                dest: dest,
                isVirtualInstallStorage: isVirtual
            ) { _ in }
            await mtpService.disconnect()
            return "已通过 MTP 上传 \(sources.count) 个路径到 \(dest)"

        default:
            throw SwitchUpdaterError.missingSource("未知 MCP 工具：\(name)")
        }
    }

    private static func requiredString(_ key: String, in args: [String: Any]) throws -> String {
        guard let val = args[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SwitchUpdaterError.missingSource("缺少必填参数：\(key)")
        }
        return val
    }

    private static func prettyJSON(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private static func writeJSON(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              var line = String(data: data, encoding: .utf8) else {
            return
        }
        line.append("\n")
        FileHandle.standardOutput.write(Data(line.utf8))
    }

    private static let allTools: [MCPToolDescriptor] = [
        MCPToolDescriptor(
            name: "list_sd_volumes",
            description: "扫描当前 Mac 上已挂载的外置/FAT/exFAT 卷，并识别是否为 Nintendo Switch SD 卡。",
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
        MCPToolDescriptor(
            name: "inspect_sd_card",
            description: "检查指定 Switch SD 卡根目录内容、文件系统及默认保留策略。",
            inputSchema: [
                "type": "object",
                "properties": ["volumePath": ["type": "string", "description": "SD 卡挂载路径，例如 /Volumes/SWITCH_SD"]],
                "required": ["volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "clean_sd_mac_junk",
            description: "清理 SD 卡上的 macOS 隐藏垃圾文件（._*、.DS_Store、__MACOSX 等）及扩展属性。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "volumePath": ["type": "string"],
                    "stripExtendedAttributes": ["type": "boolean"]
                ],
                "required": ["volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "eject_sd_volume",
            description: "刷新写入缓存并安全推出 Switch SD 卡。",
            inputSchema: [
                "type": "object",
                "properties": ["volumePath": ["type": "string"]],
                "required": ["volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "diagnose_crash_reports",
            description: "扫描并解析 SD 卡上的 Atmosphere crash_reports 与 fatal_reports，诊断崩溃模块与修复建议。",
            inputSchema: [
                "type": "object",
                "properties": ["volumePath": ["type": "string"]],
                "required": ["volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "disable_crash_module",
            description: "根据崩溃报告中的 programID 禁用或移除 /atmosphere/contents/<programID> 冲突模块。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "volumePath": ["type": "string"],
                    "programID": ["type": "string"],
                    "removeCompletely": ["type": "boolean"]
                ],
                "required": ["volumePath", "programID"]
            ]
        ),
        MCPToolDescriptor(
            name: "list_snapshots",
            description: "列出本地保存的所有大气层更新前快照备份。",
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
        MCPToolDescriptor(
            name: "create_snapshot",
            description: "为指定 SD 卡创建当前 CFW 系统文件快照（自动排除 emuMMC 与 Nintendo）。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "volumePath": ["type": "string"],
                    "note": ["type": "string"]
                ],
                "required": ["volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "restore_snapshot",
            description: "将指定快照一键回滚恢复到 Switch SD 卡（保留 emuMMC 与 Nintendo）。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "snapshotID": ["type": "string"],
                    "volumePath": ["type": "string"]
                ],
                "required": ["snapshotID", "volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "list_pack_sources",
            description: "列出内置及自定义的大气层整合包下载源。",
            inputSchema: ["type": "object", "properties": [String: Any]()]
        ),
        MCPToolDescriptor(
            name: "search_switch_themes",
            description: "搜索 Themezer / CHROMA 主题库，返回主题名称、作者、缩略图 URL 及下载地址。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "sourceID": ["type": "string"],
                    "query": ["type": "string"],
                    "limit": ["type": "integer"]
                ]
            ]
        ),
        MCPToolDescriptor(
            name: "install_switch_theme",
            description: "下载指定 Switch 主题压缩包/.nxtheme 并无污染安装到 SD 卡 /themes/ 目录。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "volumePath": ["type": "string"],
                    "downloadURL": ["type": "string"],
                    "themeName": ["type": "string"]
                ],
                "required": ["volumePath", "downloadURL"]
            ]
        ),
        MCPToolDescriptor(
            name: "install_nxthemes_installer",
            description: "获取最新版 NXThemesInstaller.nro 并安装到 SD 卡 /switch/ 目录。",
            inputSchema: [
                "type": "object",
                "properties": ["volumePath": ["type": "string"]],
                "required": ["volumePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "update_atmosphere_from_local",
            description: "从本地整合包（.zip/.7z/目录）无污染更新大气层到 SD 卡，默认自动备份快照并保留 emuMMC 与 Nintendo。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "volumePath": ["type": "string"],
                    "packagePath": ["type": "string"],
                    "createSnapshot": ["type": "boolean"],
                    "extraPreserveNames": ["type": "array", "items": ["type": "string"]]
                ],
                "required": ["volumePath", "packagePath"]
            ]
        ),
        MCPToolDescriptor(
            name: "mtp_connect_and_list",
            description: "通过 USB 连接 Switch DBI MTP responder 并列出存储分区及目录文件。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "storageId": ["type": "integer"],
                    "path": ["type": "string"]
                ]
            ]
        ),
        MCPToolDescriptor(
            name: "mtp_upload_files",
            description: "通过 USB MTP 无污染上传本地文件/文件夹到 Switch（支持 DBI 虚拟安装区）。",
            inputSchema: [
                "type": "object",
                "properties": [
                    "storageId": ["type": "integer"],
                    "destPath": ["type": "string"],
                    "localPaths": ["type": "array", "items": ["type": "string"]]
                ],
                "required": ["storageId", "localPaths"]
            ]
        )
    ]
}
