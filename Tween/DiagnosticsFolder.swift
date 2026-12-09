import Foundation

/// Where Tween writes its logs.
///
/// While the project folder is next to the app being developed, everything goes to
/// `~/Projects/Tween/Diagnostics` - the place the handoff notes and every measurement point at.
/// Anyone running Tween from `/Applications` without the source has no such folder, so the logs
/// fall back to `~/Library/Logs/Tween` instead of silently writing nowhere.
enum DiagnosticsFolder {
    static let url: URL = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let project = home.appendingPathComponent("Projects/Tween/Diagnostics")
        if FileManager.default.fileExists(atPath: project.path) { return project }
        let logs = home.appendingPathComponent("Library/Logs/Tween")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs
    }()
}
