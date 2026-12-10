// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Checks GitHub Releases and, when asked, swaps this build for the newest
/// one and relaunches. The swap can only happen from a real `.app` bundle the
/// user can write to; a build-directory binary or a read-only volume falls
/// back to opening the release page, so a development run can never eat the
/// thing it is testing.
@MainActor
final class UpdateService: ObservableObject {
    struct Release: Equatable {
        let version: String
        let zipURL: URL
        let pageURL: URL
    }

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case working
        case failed

        var release: Release? {
            if case .available(let release) = self { return release }
            return nil
        }
    }

    static let shared = UpdateService()

    @Published private(set) var phase: Phase = .idle

    /// A hot update only reports bytes when it can actually replace the app.
    var canInstall: Bool { Self.installedBundleURL() != nil }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    private static let latestReleaseURL =
        URL(string: "https://api.github.com/repos/demo007x/nextcap/releases/latest")!
    private static let checkInterval: TimeInterval = 24 * 60 * 60
    private static let lastCheckKey = "nextcapUpdateLastCheck"
    private var task: Task<Void, Never>?

    private init() {}

    /// Startup and settings-pane check, at most once a day. Network failures
    /// stay silent: a laptop without a connection should not meet an error
    /// dialog for something it never asked about.
    func autoCheckIfDue() {
        switch phase {
        case .checking, .working, .available:
            return
        case .idle, .upToDate, .failed:
            break
        }
        if let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < Self.checkInterval {
            return
        }
        check(silent: true)
    }

    func check(silent: Bool = false) {
        guard phase != .checking, phase != .working else { return }
        phase = .checking
        task?.cancel()
        task = Task { [weak self] in
            do {
                let release = try await Self.fetchLatest()
                guard let self, !Task.isCancelled else { return }
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                if Self.isNewer(release.version, than: self.currentVersion) {
                    self.phase = .available(release)
                } else {
                    self.phase = .upToDate
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = silent ? .idle : .failed
            }
        }
    }

    func downloadAndInstall() {
        guard case .available(let release) = phase else { return }
        guard let target = Self.installedBundleURL() else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        phase = .working
        Task {
            do {
                let zip = try await Self.download(release.zipURL)
                let app = try Self.unpack(zip, expecting: release.version)
                try Self.install(app, over: target, fallback: release.pageURL)
                // The helper is waiting for this pid to disappear.
                NSApp.terminate(nil)
            } catch {
                self.phase = .failed
                NSWorkspace.shared.open(release.pageURL)
            }
        }
    }

    // MARK: - Network

    private static func fetchLatest() async throws -> Release {
        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NextCap", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let page = (object["html_url"] as? String).flatMap(URL.init(string:))
        else { throw UpdateError.badResponse }
        let assets = object["assets"] as? [[String: Any]] ?? []
        guard let zip = assets.first(where: {
            ($0["name"] as? String)?.hasSuffix("-universal.zip") == true
        }),
              let zipURL = (zip["browser_download_url"] as? String).flatMap(URL.init(string:))
        else { throw UpdateError.missingAsset }
        return Release(version: normalized(tag), zipURL: zipURL, pageURL: page)
    }

    private static func download(_ url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.setValue("NextCap", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError.downloadFailed
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("nextcap-update-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    // MARK: - Swap

    private static func unpack(_ zip: URL, expecting version: String) throws -> URL {
        defer { try? FileManager.default.removeItem(at: zip) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nextcap-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, directory.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError.unpackFailed }
        let app = directory.appendingPathComponent("NextCap.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let found = info["CFBundleShortVersionString"] as? String,
              found == version
        else { throw UpdateError.versionMismatch }
        return app
    }

    /// Hands the swap to a detached shell that waits for this process to end:
    /// a bundle cannot be replaced while the system still has it mapped.
    /// A failed copy restores the backup, so a bad download never leaves the
    /// user without an app.
    private static func install(_ app: URL, over target: URL, fallback: URL) throws {
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("nextcap-update-\(UUID().uuidString).sh")
        let backup = target.deletingLastPathComponent()
            .appendingPathComponent(target.lastPathComponent + ".update-backup")
        let body = """
        #!/bin/sh
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        rm -rf \(quoted(backup.path))
        mv \(quoted(target.path)) \(quoted(backup.path)) || {
          /usr/bin/open \(quoted(target.path))
          /usr/bin/open \(quoted(fallback.absoluteString))
          exit 1
        }
        if /usr/bin/ditto \(quoted(app.path)) \(quoted(target.path)); then
          /usr/bin/xattr -dr com.apple.quarantine \(quoted(target.path)) 2>/dev/null
          rm -rf \(quoted(backup.path))
          /usr/bin/open \(quoted(target.path))
        else
          rm -rf \(quoted(target.path))
          mv \(quoted(backup.path)) \(quoted(target.path))
          /usr/bin/open \(quoted(target.path))
          /usr/bin/open \(quoted(fallback.absoluteString))
        fi
        rm -rf \(quoted(app.deletingLastPathComponent().path))
        rm -f "$0"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = [script.path]
        try shell.run()
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Versions

    nonisolated static func normalized(_ tag: String) -> String {
        tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    }

    /// Dotted numeric comparison, so 0.1.10 is newer than 0.1.9.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    private static func installedBundleURL() -> URL? {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "app",
              !url.path.contains("AppTranslocation"),
              FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
        else { return nil }
        return url
    }

    private enum UpdateError: Error {
        case badResponse
        case missingAsset
        case downloadFailed
        case unpackFailed
        case versionMismatch
    }
}
