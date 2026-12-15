import AppKit
import Foundation

public struct USBConflictProcess: Identifiable, Hashable, Sendable {
    public let id: Int32
    public let pid: Int32
    public let processName: String
    public let displayName: String

    public init(pid: Int32, processName: String, displayName: String) {
        self.id = pid
        self.pid = pid
        self.processName = processName
        self.displayName = displayName
    }
}

public struct MtpDeviceSummary: Codable, Hashable, Sendable {
    public let manufacturer: String
    public let model: String
    public let serialNumber: String
    public let isSwitchDBI: Bool

    public var displayTitle: String {
        let joined = [manufacturer, model].filter { !$0.isEmpty }.joined(separator: " ")
        if joined.isEmpty {
            return isSwitchDBI ? "Nintendo Switch (DBI)" : "MTP 设备"
        }
        return isSwitchDBI ? "\(joined) (DBI)" : joined
    }
}

public struct MtpStorageItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UInt32
    public let description: String
    public let volumeIdentifier: String
    public let maxCapacity: UInt64
    public let freeSpaceInBytes: UInt64

    public var displayName: String {
        if !description.isEmpty { return description }
        if !volumeIdentifier.isEmpty { return volumeIdentifier }
        return "Storage \(id)"
    }

    public var isDBIVirtualInstallStorage: Bool {
        let lower = displayName.lowercased()
        return lower.contains("install") || lower.contains("installed games")
    }
}

public struct MtpFileEntry: Codable, Identifiable, Hashable, Sendable {
    public let objectId: UInt32
    public let name: String
    public let fullPath: String
    public let parentPath: String
    public let isDir: Bool
    public let size: Int64
    public let modTime: String

    public var id: String { "\(objectId)-\(fullPath)" }

    public var fileExtension: String {
        isDir ? "文件夹" : (name as NSString).pathExtension.uppercased()
    }
}

public struct MtpTransferProgress: Sendable {
    public let fileName: String
    public let sentBytes: Int64
    public let totalBytes: Int64
    public let percent: Double
    public let speedMBps: Double
    public let filesSent: Int64
    public let totalFiles: Int64
}

public enum MtpTransferKind: String, Sendable {
    case upload = "上传"
    case download = "下载"
    case delete = "删除"
}

public struct MtpTransferTaskItem: Identifiable, Hashable, Sendable {
    public enum Status: String, Sendable {
        case pending = "排队中"
        case running = "执行中"
        case completed = "已完成"
        case cancelled = "已取消"
        case failed = "失败"
    }

    public let id: UUID
    public let kind: MtpTransferKind
    public let title: String
    public let storageId: UInt32
    public let sources: [String]
    public let destination: String
    public let deleteEntries: [MtpFileEntry]
    public let isVirtualInstallStorage: Bool
    public var status: Status
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        kind: MtpTransferKind,
        title: String,
        storageId: UInt32,
        sources: [String] = [],
        destination: String = "",
        deleteEntries: [MtpFileEntry] = [],
        isVirtualInstallStorage: Bool = false,
        status: Status = .pending,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.storageId = storageId
        self.sources = sources
        self.destination = destination
        self.deleteEntries = deleteEntries
        self.isVirtualInstallStorage = isVirtualInstallStorage
        self.status = status
        self.errorMessage = errorMessage
    }
}

public actor MtpService {
    private struct FilePropWire: Encodable {
        let objectId: UInt32
        let fullPath: String
    }

    private struct WireRequest: Encodable {
        let id: String
        let cmd: String
        let storageId: UInt32?
        let path: String?
        let objectId: UInt32?
        let newName: String?
        let sources: [String]?
        let dest: String?
        let props: [FilePropWire]?
        let virtualMtp: Bool?
    }

    private struct WireResponse: Decodable {
        let id: String?
        let type: String
        let ok: Bool?
        let error: String?
        let device: MtpDeviceSummary?
        let storages: [MtpStorageItem]?
        let entries: [MtpFileEntry]?
        let fileName: String?
        let sentBytes: Int64?
        let totalBytes: Int64?
        let percent: Double?
        let speedMBps: Double?
        let filesSent: Int64?
        let totalFiles: Int64?
        let cancelled: Bool?
    }

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var readerTask: Task<Void, Never>?
    private var pendingContinuations: [String: CheckedContinuation<WireResponse, Error>] = [:]
    private var isRequestInFlight = false
    private var requestWaiters: [CheckedContinuation<Void, Never>] = []
    private var activeProgressHandler: (@Sendable (MtpTransferProgress) async -> Void)?

    public init() {}

    public static func helperExecutableURL() -> URL? {
        let fm = FileManager.default
        if let bundleExecDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let bundled = bundleExecDir.appendingPathComponent("switch-mtp-helper")
            if fm.isExecutableFile(atPath: bundled.path) {
                return bundled
            }
        }
        let candidates = [
            "/Applications/Switch 助手.app/Contents/MacOS/switch-mtp-helper",
            "/Applications/大气层更新助手.app/Contents/MacOS/switch-mtp-helper"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    public static func scanConflictingUSBProcesses() async -> [USBConflictProcess] {
        let targets: [(match: String, label: String)] = [
            ("PTPCamera", "macOS 相机/图像捕捉后台进程 (PTPCamera)"),
            ("Android File Transfer", "Android File Transfer"),
            ("Android File Transfer Agent", "Android File Transfer 后台"),
            ("Dropbox", "Dropbox 网盘同步"),
            ("Google Drive", "Google Drive 网盘同步"),
            ("OneDrive", "OneDrive 网盘同步")
        ]

        guard let result = try? await ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-axo", "pid=,comm="]
        ), result.exitCode == 0 else {
            return []
        }

        var found: [USBConflictProcess] = []
        for rawLine in result.stdout.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard let spaceIdx = trimmed.firstIndex(where: { $0.isWhitespace }) else { continue }
            let pidStr = String(trimmed[..<spaceIdx])
            let comm = String(trimmed[spaceIdx...]).trimmingCharacters(in: .whitespaces)
            guard let pid = Int32(pidStr) else { continue }
            let procBase = URL(fileURLWithPath: comm).lastPathComponent

            for target in targets {
                if procBase.localizedCaseInsensitiveContains(target.match) || comm.localizedCaseInsensitiveContains(target.match) {
                    if !found.contains(where: { $0.pid == pid }) {
                        found.append(USBConflictProcess(pid: pid, processName: procBase, displayName: target.label))
                    }
                    break
                }
            }
        }
        return found
    }

    public static func terminateConflictingProcesses(_ processes: [USBConflictProcess]) async {
        for proc in processes {
            _ = try? await ProcessRunner.run(
                executable: "/bin/kill",
                arguments: ["-TERM", "\(proc.pid)"]
            )
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    public static func isMacJunkPath(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        if name.hasPrefix("._") { return true }
        return SDCardService.macSystemJunkTopLevelNames.contains(lower)
    }

    public func connect() async throws -> (MtpDeviceSummary, [MtpStorageItem]) {
        try ensureHelperRunning()
        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "connect",
            storageId: nil,
            path: nil,
            objectId: nil,
            newName: nil,
            sources: nil,
            dest: nil,
            props: nil,
            virtualMtp: nil
        ))
        guard resp.ok == true, let device = resp.device else {
            throw SwitchUpdaterError.ioError(resp.error ?? "未检测到 Switch / MTP 设备，请确认已开启 DBI MTP responder。")
        }
        return (device, resp.storages ?? [])
    }

    public func disconnect() async {
        guard process?.isRunning == true else {
            cleanupProcess()
            return
        }
        _ = try? await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "disconnect",
            storageId: nil,
            path: nil,
            objectId: nil,
            newName: nil,
            sources: nil,
            dest: nil,
            props: nil,
            virtualMtp: nil
        ))
    }

    public func listDirectory(storageId: UInt32, path: String) async throws -> [MtpFileEntry] {
        try ensureHelperRunning()
        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "ls",
            storageId: storageId,
            path: path,
            objectId: nil,
            newName: nil,
            sources: nil,
            dest: nil,
            props: nil,
            virtualMtp: nil
        ))
        guard resp.ok == true else {
            throw SwitchUpdaterError.ioError(resp.error ?? "读取目录失败")
        }
        return resp.entries ?? []
    }

    public func makeDirectory(storageId: UInt32, path: String) async throws {
        try ensureHelperRunning()
        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "mkdir",
            storageId: storageId,
            path: path,
            objectId: nil,
            newName: nil,
            sources: nil,
            dest: nil,
            props: nil,
            virtualMtp: nil
        ))
        guard resp.ok == true else {
            throw SwitchUpdaterError.ioError(resp.error ?? "创建文件夹失败")
        }
    }

    public func deleteObjectsBatch(
        storageId: UInt32,
        entries: [MtpFileEntry],
        onProgress: @escaping @Sendable (MtpTransferProgress) async -> Void
    ) async throws {
        try ensureHelperRunning()
        activeProgressHandler = onProgress
        defer { activeProgressHandler = nil }

        let props = entries.map { FilePropWire(objectId: $0.objectId, fullPath: $0.fullPath) }
        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "rmBatch",
            storageId: storageId,
            path: nil,
            objectId: nil,
            newName: nil,
            sources: nil,
            dest: nil,
            props: props,
            virtualMtp: nil
        ))
        if resp.cancelled == true {
            throw CancellationError()
        }
        guard resp.ok == true else {
            throw SwitchUpdaterError.ioError(resp.error ?? "批量删除失败")
        }
    }

    public func renameObject(storageId: UInt32, objectId: UInt32, path: String, newName: String) async throws {
        try ensureHelperRunning()
        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "rename",
            storageId: storageId,
            path: path,
            objectId: objectId,
            newName: newName,
            sources: nil,
            dest: nil,
            props: nil,
            virtualMtp: nil
        ))
        guard resp.ok == true else {
            throw SwitchUpdaterError.ioError(resp.error ?? "重命名失败")
        }
    }

    public func upload(
        storageId: UInt32,
        sources: [String],
        dest: String,
        isVirtualInstallStorage: Bool,
        onProgress: @escaping @Sendable (MtpTransferProgress) async -> Void
    ) async throws {
        try ensureHelperRunning()
        activeProgressHandler = onProgress
        defer { activeProgressHandler = nil }

        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "upload",
            storageId: storageId,
            path: nil,
            objectId: nil,
            newName: nil,
            sources: sources,
            dest: dest,
            props: nil,
            virtualMtp: isVirtualInstallStorage
        ))
        if resp.cancelled == true {
            throw CancellationError()
        }
        guard resp.ok == true else {
            throw SwitchUpdaterError.ioError(resp.error ?? "上传失败")
        }
    }

    public func download(
        storageId: UInt32,
        sources: [String],
        destDir: String,
        onProgress: @escaping @Sendable (MtpTransferProgress) async -> Void
    ) async throws {
        try ensureHelperRunning()
        activeProgressHandler = onProgress
        defer { activeProgressHandler = nil }

        let resp = try await sendSerializedRequest(WireRequest(
            id: UUID().uuidString,
            cmd: "download",
            storageId: storageId,
            path: nil,
            objectId: nil,
            newName: nil,
            sources: sources,
            dest: destDir,
            props: nil,
            virtualMtp: nil
        ))
        if resp.cancelled == true {
            throw CancellationError()
        }
        guard resp.ok == true else {
            throw SwitchUpdaterError.ioError(resp.error ?? "下载失败")
        }
    }

    public func cancelActiveTransfer() {
        guard let stdinHandle, process?.isRunning == true else { return }
        let cancelReq = WireRequest(
            id: UUID().uuidString,
            cmd: "cancel",
            storageId: nil,
            path: nil,
            objectId: nil,
            newName: nil,
            sources: nil,
            dest: nil,
            props: nil,
            virtualMtp: nil
        )
        if let data = try? JSONEncoder().encode(cancelReq) {
            var line = data
            line.append(0x0A)
            try? stdinHandle.write(contentsOf: line)
        }
    }

    public func shutdown() {
        if let stdinHandle, process?.isRunning == true {
            let quitReq = WireRequest(
                id: UUID().uuidString,
                cmd: "quit",
                storageId: nil,
                path: nil,
                objectId: nil,
                newName: nil,
                sources: nil,
                dest: nil,
                props: nil,
                virtualMtp: nil
            )
            if let data = try? JSONEncoder().encode(quitReq) {
                var line = data
                line.append(0x0A)
                try? stdinHandle.write(contentsOf: line)
            }
        }
        cleanupProcess()
    }

    private func acquireRequestSlot() async {
        if !isRequestInFlight {
            isRequestInFlight = true
            return
        }
        await withCheckedContinuation { continuation in
            requestWaiters.append(continuation)
        }
    }

    private func releaseRequestSlot() {
        if !requestWaiters.isEmpty {
            let next = requestWaiters.removeFirst()
            next.resume()
        } else {
            isRequestInFlight = false
        }
    }

    private func ensureHelperRunning() throws {
        if let proc = process, proc.isRunning {
            return
        }
        cleanupProcess()

        guard let execURL = Self.helperExecutableURL() else {
            throw SwitchUpdaterError.missingSource("未找到内置 MTP 服务组件（switch-mtp-helper），请重新构建应用。")
        }

        let proc = Process()
        proc.executableURL = execURL
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        // Strict FIFO serial line reader on dedicated DispatchQueue (prevents chunk reordering deadlocks)
        let lineStream = AsyncStream<Data> { continuation in
            let readHandle = outPipe.fileHandleForReading
            let queue = DispatchQueue(label: "local.baimochen.SwitchUpdater.mtpStdoutReader")
            queue.async {
                var buffer = Data()
                while true {
                    let chunk = readHandle.availableData
                    if chunk.isEmpty {
                        if !buffer.isEmpty {
                            continuation.yield(buffer)
                            buffer.removeAll()
                        }
                        continuation.finish()
                        break
                    }
                    buffer.append(chunk)
                    while let nlIdx = buffer.firstIndex(of: 0x0A) {
                        let line = buffer.subdata(in: 0..<nlIdx)
                        buffer.removeSubrange(0...nlIdx)
                        if !line.isEmpty {
                            continuation.yield(line)
                        }
                    }
                }
            }
        }

        readerTask = Task { [weak self] in
            for await lineData in lineStream {
                await self?.handleStdoutLine(lineData)
            }
            await self?.handleProcessTerminated()
        }

        try proc.run()
        self.process = proc
        self.stdinHandle = inPipe.fileHandleForWriting
    }

    private func sendSerializedRequest(_ request: WireRequest) async throws -> WireResponse {
        await acquireRequestSlot()
        defer { releaseRequestSlot() }

        guard let stdinHandle, process?.isRunning == true else {
            throw SwitchUpdaterError.ioError("MTP 后台通道未就绪")
        }

        let data = try JSONEncoder().encode(request)
        var line = data
        line.append(0x0A)

        return try await withCheckedThrowingContinuation { continuation in
            self.pendingContinuations[request.id] = continuation
            do {
                try stdinHandle.write(contentsOf: line)
            } catch {
                self.pendingContinuations.removeValue(forKey: request.id)
                continuation.resume(throwing: SwitchUpdaterError.ioError("发送指令失败：\(error.localizedDescription)"))
            }
        }
    }

    private func handleStdoutLine(_ lineData: Data) async {
        guard let resp = try? JSONDecoder().decode(WireResponse.self, from: lineData) else {
            return
        }
        if resp.type == "ack" {
            return
        }
        if resp.type == "progress" {
            if let handler = activeProgressHandler {
                let progress = MtpTransferProgress(
                    fileName: resp.fileName ?? "",
                    sentBytes: resp.sentBytes ?? 0,
                    totalBytes: resp.totalBytes ?? 0,
                    percent: resp.percent ?? 0,
                    speedMBps: resp.speedMBps ?? 0,
                    filesSent: resp.filesSent ?? 0,
                    totalFiles: resp.totalFiles ?? 0
                )
                await handler(progress)
            }
            return
        }
        if let reqID = resp.id, let cont = pendingContinuations.removeValue(forKey: reqID) {
            cont.resume(returning: resp)
        } else if resp.id == nil, let firstKey = pendingContinuations.keys.first,
                  let cont = pendingContinuations.removeValue(forKey: firstKey) {
            cont.resume(returning: resp)
        }
    }

    private func handleProcessTerminated() {
        let drained = pendingContinuations
        pendingContinuations.removeAll()
        for (_, cont) in drained {
            cont.resume(throwing: SwitchUpdaterError.ioError("MTP 后台服务意外退出或连接断开"))
        }
        cleanupProcess()
    }

    private func cleanupProcess() {
        readerTask?.cancel()
        readerTask = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdinHandle = nil
    }
}
