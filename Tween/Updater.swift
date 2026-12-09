import AppKit
import Foundation

/// Checks GitHub for a newer release, and installs it when you ask.
///
/// No third-party updater framework: one HTTPS request when you press the button, then a disk image that
/// is downloaded, mounted, copied over this app and reopened. Nothing runs in the background, and the
/// check is the only network traffic Tween ever makes.
enum Updater {
    struct Release {
        let version: String
        let dmg: URL
    }

    enum Failure: Error, CustomStringConvertible {
        case network(String)
        case noRelease
        case noDiskImage
        case install(String)

        var description: String {
            switch self {
            case .network(let why): return "Couldn't reach GitHub: \(why)"
            case .noRelease: return "No release has been published yet."
            case .noDiskImage: return "The latest release has no disk image attached."
            case .install(let why): return "Couldn't install: \(why)"
            }
        }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private static let latest = URL(string: "https://api.github.com/repos/sjdsjadjajdjsa/tween/releases/latest")!

    /// Nil means this build is already the newest release.
    static func check(_ done: @escaping (Result<Release?, Failure>) -> Void) {
        var request = URLRequest(url: latest)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error { return done(.failure(.network(error.localizedDescription))) }
            guard let http = response as? HTTPURLResponse else { return done(.failure(.network("no response"))) }
            // The repository is public, so 404 here means there is no published release.
            if http.statusCode == 404 { return done(.failure(.noRelease)) }
            guard http.statusCode == 200, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return done(.failure(.network("HTTP \(http.statusCode)")))
            }
            guard let tag = json["tag_name"] as? String else { return done(.failure(.noRelease)) }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            guard isNewer(version, than: currentVersion) else { return done(.success(nil)) }
            let assets = json["assets"] as? [[String: Any]] ?? []
            guard let dmg = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".dmg") == true }),
                  let text = dmg["browser_download_url"] as? String, let url = URL(string: text) else {
                return done(.failure(.noDiskImage))
            }
            done(.success(Release(version: version, dmg: url)))
        }.resume()
    }

    /// Compares dotted versions by number, so 0.10 beats 0.9 (a string compare would not).
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    /// Downloads the image, copies the app out of it over this one, then reopens.
    static func install(_ release: Release,
                        progress: @escaping (String) -> Void,
                        done: @escaping (Result<Void, Failure>) -> Void) {
        progress("Downloading \(release.version)…")
        URLSession.shared.downloadTask(with: release.dmg) { temporary, _, error in
            if let error { return done(.failure(.network(error.localizedDescription))) }
            guard let temporary else { return done(.failure(.install("download produced nothing"))) }

            let work = FileManager.default.temporaryDirectory.appendingPathComponent("Tween-update-\(UUID().uuidString)")
            let image = work.appendingPathComponent("Tween.dmg")
            let mount = work.appendingPathComponent("mnt").path
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: temporary, to: image)
                try FileManager.default.createDirectory(atPath: mount, withIntermediateDirectories: true)
            } catch {
                return done(.failure(.install(error.localizedDescription)))
            }

            progress("Opening the update…")
            guard run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-quiet", "-mountpoint", mount]) else {
                return done(.failure(.install("the disk image didn't open")))
            }
            defer { _ = run("/usr/bin/hdiutil", ["detach", mount, "-quiet"]) }

            guard let appName = (try? FileManager.default.contentsOfDirectory(atPath: mount))?.first(where: { $0.hasSuffix(".app") }) else {
                return done(.failure(.install("no app inside the disk image")))
            }
            let destination = Bundle.main.bundleURL
            let staged = destination.path + ".new"
            try? FileManager.default.removeItem(atPath: staged)

            progress("Installing…")
            guard run("/usr/bin/ditto", [mount + "/" + appName, staged]) else {
                return done(.failure(.install("copying the new app failed")))
            }
            // Replace in place: the running process keeps the old copy in memory, and we quit right after.
            do {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: URL(fileURLWithPath: staged))
            } catch {
                return done(.failure(.install(error.localizedDescription)))
            }

            DispatchQueue.main.async {
                progress("Reopening Tween…")
                // Opening the app while this copy runs would only bring this copy forward, and two copies at
                // once would fight over the capture card. So a tiny helper waits for this process to end,
                // then opens the new one.
                let relaunch = Process()
                relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
                relaunch.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; "
                                      + "do /bin/sleep 0.2; done; /usr/bin/open \"$0\"", destination.path]
                try? relaunch.run()
                NSApp.terminate(nil)
            }
        }.resume()
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
