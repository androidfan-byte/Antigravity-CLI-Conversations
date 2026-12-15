import Foundation

public struct CachedTranscriptPayload: Sendable {
    public let id: String
    public let entries: [TranscriptEntry]
    public let renderedBlocks: [String: [RenderedBlock]]
    public let estimatedBytes: Int

    public init(id: String, entries: [TranscriptEntry], renderedBlocks: [String: [RenderedBlock]]) {
        self.id = id
        self.entries = entries
        self.renderedBlocks = renderedBlocks

        var bytes = 0
        for entry in entries {
            bytes += entry.text.utf8.count + 128
        }
        for blocks in renderedBlocks.values {
            for block in blocks {
                switch block {
                case .markdown(_, let attr), .heading(_, _, let attr), .bulletItem(_, _, _, let attr):
                    bytes += attr.characters.count * 3 + 128
                case .plain(_, let text):
                    bytes += text.utf8.count
                case .code(_, _, let code):
                    bytes += code.utf8.count
                }
            }
        }
        self.estimatedBytes = max(bytes, 1)
    }
}

private final class CachedTranscriptBox: NSObject {
    let payload: CachedTranscriptPayload

    init(_ payload: CachedTranscriptPayload) {
        self.payload = payload
    }
}

/// Thread-safe, strictly bounded transcript cache backed by `NSCache` with explicit
/// count and byte-cost limits plus memory-pressure eviction support.
public final class BoundedTranscriptCache: NSObject, NSCacheDelegate, @unchecked Sendable {
    private let cache = NSCache<NSString, CachedTranscriptBox>()
    private let lock = NSLock()
    private var entriesMeta: [(id: String, cost: Int)] = []

    public let countLimit: Int
    public let totalCostLimit: Int

    public init(countLimit: Int = 3, totalCostLimit: Int = 24 * 1024 * 1024) {
        self.countLimit = max(1, countLimit)
        self.totalCostLimit = max(1024, totalCostLimit)
        super.init()
        cache.countLimit = self.countLimit
        cache.totalCostLimit = self.totalCostLimit
        cache.evictsObjectsWithDiscardedContent = true
        cache.delegate = self
    }

    public func get(_ id: String) -> CachedTranscriptPayload? {
        lock.lock()
        defer { lock.unlock() }
        guard let box = cache.object(forKey: id as NSString) else {
            entriesMeta.removeAll { $0.id == id }
            return nil
        }
        if let idx = entriesMeta.firstIndex(where: { $0.id == id }) {
            let item = entriesMeta.remove(at: idx)
            entriesMeta.append(item)
        }
        return box.payload
    }

    public func contains(_ id: String) -> Bool {
        get(id) != nil
    }

    public func set(_ payload: CachedTranscriptPayload) {
        lock.lock()
        defer { lock.unlock() }

        let id = payload.id
        let cost = min(payload.estimatedBytes, totalCostLimit)
        entriesMeta.removeAll { $0.id == id }

        let box = CachedTranscriptBox(payload)
        cache.setObject(box, forKey: id as NSString, cost: cost)
        entriesMeta.append((id: id, cost: cost))

        trimLocked(keeping: id)
    }

    public func invalidate(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        entriesMeta.removeAll { $0.id == id }
        cache.removeObject(forKey: id as NSString)
    }

    public func evictNonActive(keeping activeID: String?) {
        lock.lock()
        defer { lock.unlock() }
        let toRemove = entriesMeta.filter { $0.id != activeID }.map(\.id)
        for id in toRemove {
            cache.removeObject(forKey: id as NSString)
        }
        entriesMeta.removeAll { $0.id != activeID }
    }

    private func trimLocked(keeping newestID: String) {
        while entriesMeta.count > countLimit {
            guard let evictIdx = entriesMeta.firstIndex(where: { $0.id != newestID }) else { break }
            let removed = entriesMeta.remove(at: evictIdx)
            cache.removeObject(forKey: removed.id as NSString)
        }

        var totalCost = entriesMeta.reduce(0) { $0 + $1.cost }
        while totalCost > totalCostLimit, entriesMeta.count > 1 {
            guard let evictIdx = entriesMeta.firstIndex(where: { $0.id != newestID }) else { break }
            let removed = entriesMeta.remove(at: evictIdx)
            totalCost -= removed.cost
            cache.removeObject(forKey: removed.id as NSString)
        }
    }

    public func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject obj: Any) {
        guard let box = obj as? CachedTranscriptBox else { return }
        let evictedID = box.payload.id
        if lock.try() {
            entriesMeta.removeAll { $0.id == evictedID }
            lock.unlock()
        }
    }
}
