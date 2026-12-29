import Foundation

final class ProfileLoadDiagnostics {
    static let shared = ProfileLoadDiagnostics { TFLogger.shared.error($0) }

    private struct Revision: Equatable {
        let modified: Date?
        let fileNumber: UInt64?
        let size: UInt64?
        let contentHash: Int?
    }

    private struct Rejections {
        let revision: Revision
        var messages: Set<String> = []
    }

    private let lock = NSLock()
    private var rejections: [String: Rejections] = [:]
    private let log: (String) -> Void

    init(log: @escaping (String) -> Void) {
        self.log = log
    }

    func reject(_ file: URL, data: Data? = nil, message: String) {
        let path = file.standardizedFileURL.path
        // Fresh attributes, even when a caller reuses the same URL on reload.
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let revision = Revision(modified: attributes?[.modificationDate] as? Date,
                                fileNumber: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
                                size: (attributes?[.size] as? NSNumber)?.uint64Value,
                                contentHash: data?.hashValue)
        let wasInserted = lock.withLock {
            if rejections[path]?.revision != revision {
                rejections[path] = Rejections(revision: revision)
            }
            return rejections[path, default: Rejections(revision: revision)].messages.insert(message).inserted
        }
        if wasInserted { log(message) }
    }

    func clear(_ file: URL) {
        lock.withLock { _ = rejections.removeValue(forKey: file.standardizedFileURL.path) }
    }
}
