import Darwin
import Foundation

/// Shared by both targets so launch markers and the host settings use one ID.
nonisolated enum SharedAppGroup {
    static let hostBundleIdentifier = "iuxt.cat"
    static let identifier = "group.\(hostBundleIdentifier)"

    static let realHomeDirectory: URL = {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else {
            return FileManager.default.homeDirectoryForCurrentUser
        }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
    }()

    /// 本地签名无法获得 App Group 授权，改用双方明确获准访问的普通目录。
    /// getpwuid 返回真实用户目录；沙盒内的 homeDirectoryForCurrentUser 指向应用容器。
    static var containerURL: URL? {
#if RC_LOCAL_BUILD
        return realHomeDirectory
            .appendingPathComponent("Library/Application Support/CatLocal", isDirectory: true)
#else
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
#endif
    }
}
