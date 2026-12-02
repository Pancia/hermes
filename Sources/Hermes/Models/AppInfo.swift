import Foundation

/// Old caches also hold an "icon" key (a PNG path); the decoder ignores it.
struct AppInfo: Codable {
    let name: String
    let path: String
    var lastUsed: Double?
}
