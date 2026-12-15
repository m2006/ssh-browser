import Combine
import Foundation

enum FastDownloadState: Equatable {
    case queued
    case preparing
    case downloading
    case paused
    case failed(String)

    var title: String {
        switch self {
        case .queued: return "排队中"
        case .preparing: return "准备中"
        case .downloading: return "下载中"
        case .paused: return "已暂停"
        case .failed(let message): return message
        }
    }

    var isActive: Bool {
        switch self {
        case .queued, .preparing, .downloading: return true
        default: return false
        }
    }
}

struct FastDownloadJob: Identifiable {
    let id: UUID
    var url: URL
    var fileName: String
    var totalBytes: Int64
    var receivedBytes: Int64
    var state: FastDownloadState
    var connections: Int
    var speed: Int64
    var supportsRanges: Bool
    var destination: URL?
    var completedSegments: Set<Int>
    var segmentSize: Int64
    var createdAt: Date

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(receivedBytes) / Double(totalBytes))
    }
}

enum FastDownloadError: LocalizedError {
    case invalidURL
    case noContentLength
    case httpStatus(Int)
    case serverIgnoredRange
    case incomplete

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "下载地址无效。"
        case .noContentLength: return "服务器没有返回文件大小，无法分段下载。"
        case .httpStatus(let code): return "服务器返回 \(code)。"
        case .serverIgnoredRange: return "服务器没有按分段返回数据，已停止。"
        case .incomplete: return "文件没有下载完整。"
        }
    }
}

/// 多连接 HTTP 下载。前台 4MB 分段并发，写入同一个文件；暂停后可继续。
@MainActor
final class FastDownloadCenter: ObservableObject {
    @Published private(set) var jobs: [FastDownloadJob] = []
    var maxConnections = 8
    weak var downloadStore: DownloadStore?

    private let segmentSize: Int64 = 4 * 1024 * 1024
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var sinks: [UUID: FileSink] = [:]
    private var headersByJob: [UUID: [String: String]] = [:]
    private var speedSamples: [UUID: (date: Date, bytes: Int64)] = [:]

    var activeJobs: [FastDownloadJob] {
        jobs.filter { $0.state.isActive || $0.state == .paused || isFailed($0.state) }
    }

    private func isFailed(_ state: FastDownloadState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    func enqueue(
        url: URL,
        fileName: String? = nil,
        headers: [String: String] = [:],
        proxySpec: BrowserProxySpec?
    ) {
        guard url.scheme?.lowercased() == "http" || url.scheme?.lowercased() == "https" else { return }
        let name = Self.safeFileName(fileName ?? url.lastPathComponent)
        let job = FastDownloadJob(
            id: UUID(),
            url: url,
            fileName: name.isEmpty ? "download.bin" : name,
            totalBytes: 0,
            receivedBytes: 0,
            state: .queued,
            connections: maxConnections,
            speed: 0,
            supportsRanges: false,
            destination: nil,
            completedSegments: [],
            segmentSize: segmentSize,
            createdAt: Date()
        )
        jobs.insert(job, at: 0)
        headersByJob[job.id] = headers
        start(job.id, proxySpec: proxySpec)
    }

    func pause(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        update(id) { job in
            if job.state.isActive { job.state = .paused }
            job.speed = 0
        }
    }

    func resume(_ id: UUID, proxySpec: BrowserProxySpec?) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        guard job.state == .paused || isFailed(job.state) else { return }
        update(id) { $0.state = .preparing }
        start(id, proxySpec: proxySpec)
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        if let job = jobs.first(where: { $0.id == id }), let destination = job.destination {
            try? FileManager.default.removeItem(at: destination)
        }
        sinks[id]?.close()
        sinks[id] = nil
        jobs.removeAll { $0.id == id }
        headersByJob[id] = nil
        speedSamples[id] = nil
    }

    func remove(_ id: UUID) {
        cancel(id)
    }

    func clearFinished() {
        let finished = jobs.filter { !$0.state.isActive }
        for job in finished { cancel(job.id) }
    }

    // MARK: - 执行

    private func start(_ id: UUID, proxySpec: BrowserProxySpec?) {
        tasks[id]?.cancel()
        tasks[id] = Task { [weak self] in
            await self?.run(id, proxySpec: proxySpec)
        }
    }

    private func run(_ id: UUID, proxySpec: BrowserProxySpec?) async {
        guard let initial = jobs.first(where: { $0.id == id }) else { return }
        let headers = headersByJob[id] ?? [:]
        let session = makeSession(proxySpec: proxySpec)
        var sink: FileSink?

        do {
            update(id) { $0.state = .preparing }
            let probe = try await Self.probe(url: initial.url, headers: headers, session: session)
            guard !Task.isCancelled else { throw CancellationError() }

            let name = Self.safeFileName(probe.fileName ?? initial.fileName)
            // 暂停后再继续：沿用原来的目标文件和已完成分段。
            // 只有原文件已经不在了，才清空分段、换一个新文件重新下载。
            let destination: URL
            var reuseExisting = false
            if let previous = initial.destination {
                if FileManager.default.fileExists(atPath: previous.path) {
                    destination = previous
                    reuseExisting = true
                } else {
                    destination = uniqueDestination(name)
                    update(id) { job in
                        job.completedSegments = []
                        job.receivedBytes = 0
                    }
                }
            } else {
                destination = uniqueDestination(name)
            }
            update(id) { job in
                job.totalBytes = probe.size
                job.fileName = destination.lastPathComponent
                job.supportsRanges = probe.ranges
                job.destination = destination
                job.state = .downloading
            }

            if probe.ranges, probe.size > 0, probe.size >= segmentSize * 2 {
                let fileSink = try FileSink(url: destination)
                if !reuseExisting {
                    fileSink.preallocate(size: probe.size)
                }
                sink = fileSink
                sinks[id] = fileSink
                do {
                    try await downloadRanged(
                        id: id,
                        probe: probe,
                        sink: fileSink,
                        headers: headers,
                        session: session
                    )
                } catch FastDownloadError.serverIgnoredRange {
                    // 服务器声称支持 Range 但实际返回 200：清掉半成品，改单连接。
                    fileSink.close()
                    sinks[id] = nil
                    sink = nil
                    try? FileManager.default.removeItem(at: destination)
                    update(id) { job in
                        job.completedSegments = []
                        job.receivedBytes = 0
                        job.supportsRanges = false
                    }
                    try await downloadSingle(
                        id: id,
                        probe: probe,
                        destination: destination,
                        headers: headers,
                        session: session
                    )
                }
            } else {
                try await downloadSingle(
                    id: id,
                    probe: probe,
                    destination: destination,
                    headers: headers,
                    session: session
                )
            }

            guard !Task.isCancelled else { throw CancellationError() }
            if probe.size > 0 {
                let values = try? destination.resourceValues(forKeys: [.fileSizeKey])
                let actual = Int64(values?.fileSize ?? 0)
                guard actual == probe.size else { throw FastDownloadError.incomplete }
            }
            finish(id, destination: destination, source: initial.url, total: probe.size)
        } catch is CancellationError {
            update(id) { job in
                if job.state.isActive { job.state = .paused }
                job.speed = 0
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                update(id) { job in
                    if job.state.isActive { job.state = .paused }
                    job.speed = 0
                }
            } else {
                update(id) { job in
                    job.state = .failed(error.localizedDescription)
                    job.speed = 0
                }
            }
        }

        sink?.close()
        sinks[id] = nil
        tasks[id] = nil
    }

    private func downloadRanged(
        id: UUID,
        probe: Probe,
        sink: FileSink,
        headers: [String: String],
        session: URLSession
    ) async throws {
        let total = probe.size
        let segmentSize = self.segmentSize
        let count = Int((total + segmentSize - 1) / segmentSize)
        let connections = min(maxConnections, max(1, count))

        try await withThrowingTaskGroup(of: Void.self) { group in
            for worker in 0..<connections {
                group.addTask { [weak self] in
                    guard let self else { return }
                    var index = worker
                    while index < count {
                        if Task.isCancelled { throw CancellationError() }
                        let alreadyDone = await self.segmentDone(id, index)
                        if alreadyDone {
                            index += connections
                            continue
                        }

                        let start = Int64(index) * segmentSize
                        let end = min(total - 1, start + segmentSize - 1)
                        var request = URLRequest(url: probe.url)
                        request.httpMethod = "GET"
                        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
                        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

                        let (data, response) = try await session.data(for: request)
                        guard let http = response as? HTTPURLResponse else {
                            throw FastDownloadError.httpStatus(0)
                        }
                        guard http.statusCode == 206 else {
                            throw FastDownloadError.serverIgnoredRange
                        }
                        guard Int64(data.count) == end - start + 1 else {
                            throw FastDownloadError.incomplete
                        }

                        try sink.write(data, at: start)
                        await self.markSegment(id, index: index, bytes: Int64(data.count))
                        index += connections
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    private func downloadSingle(
        id: UUID,
        probe: Probe,
        destination: URL,
        headers: [String: String],
        session: URLSession
    ) async throws {
        var request = URLRequest(url: probe.url)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (temporary, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw FastDownloadError.httpStatus(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw FastDownloadError.httpStatus(http.statusCode)
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        let values = try? destination.resourceValues(forKeys: [.fileSizeKey])
        let size = Int64(values?.fileSize ?? 0)
        update(id) { job in
            job.receivedBytes = size
            job.totalBytes = max(job.totalBytes, size)
            job.speed = 0
        }
    }

    private func markSegment(_ id: UUID, index: Int, bytes: Int64) {
        guard let position = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[position].completedSegments.insert(index)
        jobs[position].receivedBytes += bytes
        updateSpeed(at: position)
    }

    private func segmentDone(_ id: UUID, _ index: Int) -> Bool {
        jobs.first(where: { $0.id == id })?.completedSegments.contains(index) ?? false
    }

    private func updateSpeed(at index: Int) {
        let id = jobs[index].id
        let now = Date()
        let bytes = jobs[index].receivedBytes
        if let sample = speedSamples[id], now.timeIntervalSince(sample.date) >= 0.5 {
            let delta = max(0, bytes - sample.bytes)
            jobs[index].speed = Int64(Double(delta) / now.timeIntervalSince(sample.date))
            speedSamples[id] = (now, bytes)
        } else if speedSamples[id] == nil {
            speedSamples[id] = (now, bytes)
        }
    }

    private func finish(_ id: UUID, destination: URL, source: URL, total: Int64) {
        guard let position = jobs.firstIndex(where: { $0.id == id }) else { return }
        let size = total > 0 ? total : jobs[position].receivedBytes
        jobs[position].receivedBytes = size
        jobs[position].totalBytes = size
        jobs[position].state = .downloading
        downloadStore?.add(
            fileName: destination.lastPathComponent,
            sourceURL: source.absoluteString,
            localURL: destination,
            byteCount: size
        )
        jobs.remove(at: position)
        headersByJob[id] = nil
        speedSamples[id] = nil
    }

    private func update(_ id: UUID, mutate: (inout FastDownloadJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&jobs[index])
    }

    // MARK: - 探测

    private struct Probe {
        var url: URL
        var size: Int64
        var ranges: Bool
        var fileName: String?
    }

    private static func probe(url: URL, headers: [String: String], session: URLSession) async throws -> Probe {
        var head = URLRequest(url: url)
        head.httpMethod = "HEAD"
        headers.forEach { head.setValue($1, forHTTPHeaderField: $0) }

        if let (_, response) = try? await session.data(for: head),
           let http = response as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            let size = max(0, http.expectedContentLength)
            let ranges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            if size > 0 || ranges {
                return Probe(
                    url: response.url ?? url,
                    size: size,
                    ranges: ranges,
                    fileName: fileName(from: http, fallback: url)
                )
            }
        }

        var get = URLRequest(url: url)
        get.httpMethod = "GET"
        headers.forEach { get.setValue($1, forHTTPHeaderField: $0) }
        get.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        // 只读到第一个字节就停，避免服务器忽略 Range 时把整个文件读进内存。
        let (bytes, response) = try await session.bytes(for: get)
        guard let http = response as? HTTPURLResponse else {
            throw FastDownloadError.httpStatus(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw FastDownloadError.httpStatus(http.statusCode)
        }
        for try await _ in bytes { break }
        var size = max(0, http.expectedContentLength)
        if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
           let totalPart = contentRange.split(separator: "/").last,
           let total = Int64(String(totalPart).trimmingCharacters(in: .whitespaces)) {
            size = total
        }
        let ranges = http.statusCode == 206
            || (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
        return Probe(
            url: response.url ?? url,
            size: size,
            ranges: ranges,
            fileName: fileName(from: http, fallback: url)
        )
    }

    private func makeSession(proxySpec: BrowserProxySpec?) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = ProxyURLSession.proxyConfigurations(from: proxySpec)
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        config.httpMaximumConnectionsPerHost = maxConnections
        return URLSession(configuration: config)
    }

    private func uniqueDestination(_ rawName: String) -> URL {
        let directory = downloadStore?.directory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = Self.safeFileName(rawName)
        var destination = directory.appendingPathComponent(name)
        var index = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            let next = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            destination = directory.appendingPathComponent(next)
            index += 1
        }
        return destination
    }

    static func safeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r\t")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "download.bin" : String(trimmed.prefix(120))
        return name == "." || name == ".." ? "download.bin" : name
    }

    private static func fileName(from response: HTTPURLResponse, fallback: URL) -> String? {
        if let disposition = response.value(forHTTPHeaderField: "Content-Disposition") {
            if let range = disposition.range(of: "filename*=UTF-8''") {
                let encoded = String(disposition[range.upperBound...])
                    .split(separator: ";").first.map(String.init) ?? ""
                if let decoded = encoded.removingPercentEncoding, !decoded.isEmpty {
                    return decoded
                }
            }
            if let range = disposition.range(of: "filename=") {
                var name = String(disposition[range.upperBound...])
                    .split(separator: ";").first.map(String.init) ?? ""
                name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if !name.isEmpty { return name }
            }
        }
        let last = fallback.lastPathComponent
        return last.isEmpty ? nil : last
    }
}

/// 线程安全的文件写入。分段并发写入同一个文件。
private final class FileSink: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()

    init(url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try FileHandle(forWritingTo: url)
    }

    func preallocate(size: Int64) {
        lock.lock()
        defer { lock.unlock() }
        try? handle.truncate(atOffset: UInt64(size))
    }

    func write(_ data: Data, at offset: Int64) throws {
        lock.lock()
        defer { lock.unlock() }
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: data)
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        try? handle.close()
    }
}
