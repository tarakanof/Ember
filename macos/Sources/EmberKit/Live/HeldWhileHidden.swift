@MainActor
public final class HeldWhileHidden {
    private var values: [String: Any] = [:]

    public init() {}

    public func value<T>(_ key: String, visible: Bool, _ read: () -> T) -> T {
        if !visible, let stored = values[key], let held = stored as? T { return held }
        let current = read()
        values[key] = current
        return current
    }
}
