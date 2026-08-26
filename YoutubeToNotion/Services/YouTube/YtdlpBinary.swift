import Foundation

/// Resolves the yt-dlp executable and keeps it current.
///
/// yt-dlp breaks whenever YouTube changes its player internals, so the copy frozen
/// inside the .app goes stale within months and every download starts failing.
/// Running `yt-dlp -U` on the bundled copy is not an option: rewriting a file
/// inside the bundle invalidates the app's code signature, and macOS then refuses
/// to launch the app at all. So the bundled binary is cloned into Application
/// Support on first run and only that working copy ever updates itself.
enum YtdlpBinary {

    /// Checking once a day is enough — yt-dlp ships releases weekly at most, and
    /// each actual update pulls ~35MB.
    private static let updateInterval: TimeInterval = 24 * 60 * 60

    /// How long `-U` may run before it is killed. A slow network should not keep
    /// a subprocess alive for the whole session.
    private static let updateTimeout: TimeInterval = 180

    static let workingCopyURL: URL = ConfigService.baseDirectory
        .appendingPathComponent("bin", isDirectory: true)
        .appendingPathComponent("yt-dlp")

    // MARK: - Resolution

    /// The executable the app should run. Prefers the self-updating working copy,
    /// and falls back to the bundled or a Homebrew-installed binary.
    static func resolve() -> URL {
        if let bundled = bundledURL {
            return prepareWorkingCopy(from: bundled) ? workingCopyURL : bundled
        }
        if FileManager.default.isExecutableFile(atPath: workingCopyURL.path) {
            return workingCopyURL
        }
        for path in ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"]
        where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return URL(fileURLWithPath: "/usr/local/bin/yt-dlp")
    }

    /// Deliberately does NOT use `Bundle.module`. SwiftPM's generated accessor looks
    /// for the resource bundle next to the .app itself (not in Contents/Resources)
    /// and otherwise falls back to the build directory of the machine that compiled
    /// it — a path that only exists here. On anyone else's Mac both lookups fail and
    /// the accessor calls `fatalError`, killing the app on launch. So the bundled
    /// binary is located by hand, and a miss is a nil rather than a crash.
    private static var bundledURL: URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        // 1. Shipped layout: Contents/Resources/Binaries/yt-dlp
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Binaries/yt-dlp"))
            // 2. SPM resource bundle, should it ever be copied there as a whole
            candidates.append(resources.appendingPathComponent(
                "YoutubeToNotion_YoutubeToNotion.bundle/Binaries/yt-dlp"))
        }
        // 3. `swift run` during development: the bundle sits next to the executable
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(
            "YoutubeToNotion_YoutubeToNotion.bundle/Binaries/yt-dlp"))

        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    /// Clones the bundled binary into Application Support when it is missing, or
    /// when the app was updated and now ships a different one. On APFS this is a
    /// copy-on-write clone, so it costs no real disk space or time.
    /// Returns whether the working copy is usable.
    @discardableResult
    private static func prepareWorkingCopy(from bundled: URL) -> Bool {
        let fm = FileManager.default
        let stamp = fileStamp(bundled)

        if fm.isExecutableFile(atPath: workingCopyURL.path),
           ConfigService.shared.ytdlpBundledStamp == stamp {
            return true
        }

        do {
            try fm.createDirectory(at: workingCopyURL.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            if fm.fileExists(atPath: workingCopyURL.path) {
                try fm.removeItem(at: workingCopyURL)
            }
            try fm.copyItem(at: bundled, to: workingCopyURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: workingCopyURL.path)
            ConfigService.shared.ytdlpBundledStamp = stamp
            // Deliberately does NOT mark the update as checked: the bundled binary
            // was frozen when the DMG was built and is stale by definition (the
            // shipped one was already 4 months behind at release), so a freshly
            // cloned working copy should update on this very launch.
            ConfigService.shared.ytdlpLastUpdateCheck = 0
            return true
        } catch {
            return false
        }
    }

    /// Size + modification time is enough to notice the app shipping a new yt-dlp;
    /// hashing 36MB on every launch is not worth it.
    private static func fileStamp(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)-\(Int(modified))"
    }

    // MARK: - Self Update

    /// Runs `yt-dlp -U` at most once a day. Safe to call on every launch and safe
    /// to fail — a stale binary still works until YouTube changes something.
    static func updateIfNeeded() async {
        let executable = resolve()

        // Never rewrite the bundled binary (breaks the app's signature) or a
        // Homebrew install (that one belongs to brew).
        guard executable == workingCopyURL else { return }

        let now = Date().timeIntervalSince1970
        guard now - ConfigService.shared.ytdlpLastUpdateCheck >= updateInterval else { return }
        ConfigService.shared.ytdlpLastUpdateCheck = now

        let result = await run(executable, args: ["-U"], timeout: updateTimeout)

        // A half-written binary would break every download from here on, so the
        // updated copy has to prove it still runs; otherwise restore the bundled one.
        let versionCheck = await run(executable, args: ["--version"], timeout: 30)
        if versionCheck?.status != 0 {
            if let bundled = bundledURL {
                ConfigService.shared.ytdlpBundledStamp = ""
                prepareWorkingCopy(from: bundled)
            }
            return
        }

        if let output = result?.output.trimmingCharacters(in: .whitespacesAndNewlines), !output.isEmpty {
            print("[yt-dlp] \(output.replacingOccurrences(of: "\n", with: " | "))")
        }
    }

    // MARK: - Process Helper

    private static func run(
        _ executable: URL,
        args: [String],
        timeout: TimeInterval
    ) async -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let buffer = OutputBuffer()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { buffer.append(chunk) }
        }

        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }

        let box = ProcessBox(process)
        let watchdog = Task {
            try await Task.sleep(for: .seconds(timeout))
            box.terminate()
        }
        defer { watchdog.cancel() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in continuation.resume() }
        }

        pipe.fileHandleForReading.readabilityHandler = nil
        buffer.append(pipe.fileHandleForReading.readDataToEndOfFile())
        return (process.terminationStatus, buffer.text())
    }
}

/// Lets the watchdog task reach the running process without making `Process`
/// itself cross a concurrency boundary.
private final class ProcessBox: @unchecked Sendable {
    private let process: Process
    init(_ process: Process) { self.process = process }
    func terminate() {
        if process.isRunning { process.terminate() }
    }
}
