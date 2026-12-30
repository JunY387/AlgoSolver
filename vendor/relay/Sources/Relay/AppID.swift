import Foundation

/// Names the build. The bundle identifier also scopes the keychain entry and the log, so a
/// personal build (see Scripts/local.env.example) keeps its own saved keys and permissions.
/// Command-line tools have no bundle and read RELAY_BUNDLE_ID instead.
enum AppID {
    static let shared = "app.relaybeta.mac"
    static let current = Bundle.main.bundleIdentifier
        ?? ProcessInfo.processInfo.environment["RELAY_BUNDLE_ID"] ?? shared
}
