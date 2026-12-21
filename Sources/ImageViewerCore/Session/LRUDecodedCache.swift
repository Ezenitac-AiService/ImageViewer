import Foundation

/// Bounded LRU cache actor enforcing `<= 8` decoded entries.
public actor LRUDecodedCache<Value: Sendable> {
    public let capacity: Int
    private var storage: [String: Value] = [:]
    private var order: [String] = []

    public init(capacity: Int = ResourceLimits.maxAllowedDecodedCacheEntries) {
        self.capacity = min(max(capacity, ResourceLimits.minDecodedCacheEntries), ResourceLimits.maxAllowedDecodedCacheEntries)
    }

    public var count: Int {
        storage.count
    }

    public func get(_ key: String) -> Value? {
        guard let value = storage[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    public func set(_ value: Value, forKey key: String) {
        if storage[key] != nil {
            order.removeAll { $0 == key }
        } else if storage.count >= capacity, let oldest = order.first {
            order.removeFirst()
            storage.removeValue(forKey: oldest)
        }
        storage[key] = value
        order.append(key)
    }

    public func clear() {
        storage.removeAll()
        order.removeAll()
    }
}
