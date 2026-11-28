import Foundation

public enum DebugLogCategory: String, CaseIterable, Codable, Sendable {
    case connectionHandshake = "CONN"
    case videoTelemetry      = "VIDEO"
    case touchLatency        = "TOUCH"
    case protocolControl     = "PROTO"
    case audioMic            = "AUDIO"

    public var title: String {
        switch self {
        case .connectionHandshake: return L10n.logCatConnTitle
        case .videoTelemetry:      return L10n.logCatVideoTitle
        case .touchLatency:        return L10n.logCatTouchTitle
        case .protocolControl:     return L10n.logCatProtoTitle
        case .audioMic:            return L10n.logCatAudioTitle
        }
    }

    public var subtitle: String {
        switch self {
        case .connectionHandshake: return L10n.logCatConnSubtitle
        case .videoTelemetry:      return L10n.logCatVideoSubtitle
        case .touchLatency:        return L10n.logCatTouchSubtitle
        case .protocolControl:     return L10n.logCatProtoSubtitle
        case .audioMic:            return L10n.logCatAudioSubtitle
        }
    }

    public var defaultEnabled: Bool {
        switch self {
        case .connectionHandshake, .videoTelemetry, .touchLatency, .protocolControl:
            return true
        case .audioMic:
            return false
        }
    }
}

public final class AppLog: @unchecked Sendable {
    public static let shared = AppLog()

    public enum Level: String {
        case verbose = "VERBOSE"
        case debug = "DEBUG"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"
    }

    public static let maxMemoryLines = 4000
    public static let maxLogFiles = 10
    public static let maxFileSizeBytes: Int64 = 2 * 1024 * 1024

    private let lock = NSLock()
    private var memoryBuffer: [(seq: UInt64, line: String)] = []
    private var nextSequenceId: UInt64 = 1
    private let writeQueue = DispatchQueue(label: "com.carautopad.applog.file", qos: .utility)
    private var currentFileHandle: FileHandle?
    private var currentFileURL: URL?
    private var currentFileBytesWritten: Int64 = 0

    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return df
    }()

    private let fileDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        return df
    }()

    public init() {
        setupLoggingDirectory()
    }

    private func logsDirectory() -> URL {
        let paths = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        let dir = paths[0].appendingPathComponent("CarAutoPadLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func setupLoggingDirectory() {
        let dir = logsDirectory()
        cleanOldLogFiles(in: dir)
        openNewLogFile(in: dir)
    }

    private func openNewLogFile(in dir: URL) {
        let filename = "log-\(fileDateFormatter.string(from: Date())).txt"
        let fileURL = dir.appendingPathComponent(filename)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
        currentFileURL = fileURL
        currentFileHandle = try? FileHandle(forWritingTo: fileURL)
        currentFileHandle?.seekToEndOfFile()
        currentFileBytesWritten = 0
    }

    private func cleanOldLogFiles(in dir: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles) else { return }
        let sorted = files.sorted {
            let d1 = (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            let d2 = (try? $1.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            return d1 < d2
        }
        if sorted.count >= Self.maxLogFiles {
            let deleteCount = sorted.count - Self.maxLogFiles + 1
            for i in 0..<deleteCount {
                try? FileManager.default.removeItem(at: sorted[i])
            }
        }
    }

    public func log(level: Level, tag: String = "CarAutoPad", message: String) {
        lock.lock()
        let timestamp = dateFormatter.string(from: Date())
        let line = "[\(timestamp)] [\(level.rawValue)] [\(tag)] \(message)"
        let seq = nextSequenceId
        nextSequenceId &+= 1
        memoryBuffer.append((seq: seq, line: line))
        if memoryBuffer.count > Self.maxMemoryLines {
            memoryBuffer.removeFirst(memoryBuffer.count - Self.maxMemoryLines)
        }
        lock.unlock()

        print(line)

        writeQueue.async { [weak self] in
            guard let self = self else { return }
            guard let data = (line + "\n").data(using: .utf8) else { return }
            self.currentFileHandle?.write(data)
            self.currentFileBytesWritten += Int64(data.count)

            if self.currentFileBytesWritten >= Self.maxFileSizeBytes {
                self.currentFileHandle?.closeFile()
                let dir = self.logsDirectory()
                self.cleanOldLogFiles(in: dir)
                self.openNewLogFile(in: dir)
            }
        }
    }

    @inline(__always) public static func isCategoryEnabled(_ category: DebugLogCategory) -> Bool {
        return ProjectionSettings.isDebugCategoryEnabled(category)
    }

    public static func category(
        _ category: DebugLogCategory,
        _ message: @autoclosure () -> String,
        tag: String? = nil,
        level: Level = .info
    ) {
        guard isCategoryEnabled(category) else { return }
        let msg = message()
        let effectiveTag = tag ?? category.rawValue
        shared.log(level: level, tag: effectiveTag, message: msg)
    }

    public static func v(_ message: String, tag: String = "CarAutoPad") {
        shared.log(level: .verbose, tag: tag, message: message)
    }

    public static func d(_ message: String, tag: String = "CarAutoPad") {
        shared.log(level: .debug, tag: tag, message: message)
    }

    public static func i(_ message: String, tag: String = "CarAutoPad") {
        shared.log(level: .info, tag: tag, message: message)
    }

    public static func w(_ message: String, tag: String = "CarAutoPad") {
        shared.log(level: .warn, tag: tag, message: message)
    }

    public static func e(_ message: String, tag: String = "CarAutoPad") {
        shared.log(level: .error, tag: tag, message: message)
    }

    public func currentLogCursor() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return nextSequenceId > 0 ? nextSequenceId - 1 : 0
    }

    public func logs(since cursor: UInt64, maxLines: Int = 4000) -> (lines: [String], truncatedCount: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard !memoryBuffer.isEmpty else {
            return ([], 0)
        }
        let firstSeq = memoryBuffer[0].seq
        var dropped = firstSeq > (cursor &+ 1) ? Int(firstSeq - cursor - 1) : 0
        let matched = memoryBuffer.lazy.filter { $0.seq > cursor }.map(\.line)
        let allMatched = Array(matched)
        if allMatched.count > maxLines {
            dropped += (allMatched.count - maxLines)
            return (Array(allMatched.suffix(maxLines)), dropped)
        }
        return (allMatched, dropped)
    }

    public func recentLogs(maxLines: Int = 4000) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let count = memoryBuffer.count
        if count <= maxLines {
            return memoryBuffer.map(\.line)
        }
        return memoryBuffer[(count - maxLines)...].map(\.line)
    }

    public func allLogText() -> String {
        return recentLogs().joined(separator: "\n")
    }

    public func clear() {
        lock.lock()
        memoryBuffer.removeAll()
        lock.unlock()

        AudioDiagnostics.shared.clear()

        writeQueue.async { [weak self] in
            guard let self = self else { return }
            self.currentFileHandle?.closeFile()
            self.currentFileHandle = nil
            if let url = self.currentFileURL {
                try? FileManager.default.removeItem(at: url)
            }
            let dir = self.logsDirectory()
            self.openNewLogFile(in: dir)
        }
    }
}
