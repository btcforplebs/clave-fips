import Foundation

/// Locked signing's wake events, in a small file in Meshign's container
/// (Library/Logs/park.log, then park.1.log), so a missed wake can be read
/// afterwards: overnight on the 12 mini (12-19) nothing said whether Meshign
/// still had its parked downloads when nine requests got no answer. Events
/// only: never a key, token or request content.
nonisolated enum ParkLog {
    static let maxBytes = 256 * 1024
    private static let lock = NSLock()
    private static let url: URL? = {
        guard let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs") else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("park.log")
    }()

    static func note(_ line: String) {
        guard let url else { return }
        lock.lock(); defer { lock.unlock() }
        let ts = ISO8601DateFormatter.string(from: Date(), timeZone: .gmt,
                                             formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        let d = Data("\(ts) \(line)\n".utf8)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size + d.count > maxBytes {
            let old = url.deletingPathExtension().appendingPathExtension("1.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: d)
        } else {
            try? d.write(to: url)
        }
    }
}
