#if DEBUG
import AppKit
@MainActor enum SelfTest { static func run(_ app: AppDelegate, _ folder: URL) { exit(1) } }
#endif
