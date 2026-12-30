import AppKit

/// A Finder menu must return synchronously, even during the first AppKit symbol
/// lookup. Schedule each miss once and publish the finished image for later menus.
nonisolated final class MenuIconCache<Key: Hashable & Sendable>: @unchecked Sendable {
    private let worker = DispatchQueue(label: "Cat.FinderSyncExt.icons", qos: .utility)
    private let lock = NSLock()
    // A present key with a nil image is pending or unavailable.
    private var images: [Key: NSImage?] = [:]

    func image(for key: Key, load: @escaping @Sendable () -> NSImage?) -> NSImage? {
        lock.withLock {
            if let cached = images[key] { return cached }
            images[key] = .some(nil)
            worker.async { [weak self] in
                guard let self else { return }
                let image = load()
                lock.withLock { images[key] = .some(image) }
            }
            return nil
        }
    }
}
