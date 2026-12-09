import AppKit
import Foundation

/// Checks `arbonomous/SideTerm` (`main`) for newer commits and builds/installs/relaunches updates in-app.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    static let repoURLString = "https://github.com/arbonomous/SideTerm.git"
    static let latestCommitAPIURL = URL(string: "https://api.github.com/repos/arbonomous/SideTerm/commits/main")!

    struct UpdateInfo: Equatable, Sendable {
        let sha: String
        let shortSHA: String
        let message: String
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(commitShort: String)
        case updateAvailable(UpdateInfo)
        case updating(stage: String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle {
        didSet {
            onUpdateStateChanged?()
        }
    }
    @Published private(set) var lastChecked: Date?

    var onUpdateStateChanged: (() -> Void)?

    private var activeBuildToken: UUID?

    private init() {}

    // MARK: - Bundle Metadata

    var installedVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1.0.0"
    }

    var installedCommitSHA: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SideTermCommitSHA") as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var installedCommitShort: String? {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "SideTermCommitShort") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let sha = installedCommitSHA {
            return String(sha.prefix(7))
        }
        return nil
    }

    var bundledSourceDir: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "SideTermSourceDir") as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var availableUpdate: UpdateInfo? {
        if case .updateAvailable(let info) = state {
            return info
        }
        return nil
    }

    var isBusy: Bool {
        switch state {
        case .checking, .updating:
            return true
        case .idle, .upToDate, .updateAvailable, .failed:
            return false
        }
    }

    // MARK: - Public Actions

    func checkForUpdates(userInitiated: Bool = false) {
        guard !isBusy else { return }
        state = .checking

        let knownCommitSHA = installedCommitSHA
        let candidates = candidateSourceDirectories()

        Task { [weak self] in
            guard let self else { return }
            do {
                let remote = try await self.fetchLatestRemoteCommit()
                let currentSHA = await self.resolveCurrentSHA(
                    bundledSHA: knownCommitSHA,
                    candidateRepos: candidates
                )

                self.lastChecked = Date()
                if let currentSHA, currentSHA.lowercased() == remote.sha.lowercased() {
                    self.state = .upToDate(commitShort: remote.shortSHA)
                } else {
                    self.state = .updateAvailable(remote)
                }
            } catch {
                if userInitiated {
                    self.state = .failed(error.localizedDescription)
                } else {
                    self.state = .idle
                }
            }
        }
    }

    func installUpdate() {
        guard !isBusy else { return }
        state = .updating(stage: "Preparing repository…")

        let candidates = candidateSourceDirectories()

        Task { [weak self] in
            guard let self else { return }
            do {
                let (repoDir, isManagedCache) = try await self.prepareRepository(candidates: candidates)

                self.state = .updating(stage: "Downloading latest updates…")
                let finalRepoDir = try await self.pullLatestMain(repoDir: repoDir, isManagedCache: isManagedCache)

                self.state = .updating(stage: "Building SideTerm (release)…")
                let buildToken = UUID()
                self.activeBuildToken = buildToken
                defer {
                    if self.activeBuildToken == buildToken {
                        self.activeBuildToken = nil
                    }
                }

                let buildScript = URL(fileURLWithPath: finalRepoDir).appendingPathComponent("build.sh").path
                _ = try await Self.runCommand(
                    executable: "/bin/bash",
                    arguments: [buildScript, "--release"],
                    workingDirectory: finalRepoDir,
                    onOutputLine: { [weak self] line in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeBuildToken == buildToken else { return }
                            if line.contains("Assembling") {
                                self.state = .updating(stage: "Assembling SideTerm.app…")
                            } else if line.contains("Ad-hoc signing") {
                                self.state = .updating(stage: "Signing SideTerm.app…")
                            }
                        }
                    }
                )
                self.activeBuildToken = nil

                let builtApp = URL(fileURLWithPath: finalRepoDir)
                    .appendingPathComponent("build/SideTerm.app")
                    .path
                guard FileManager.default.fileExists(atPath: builtApp) else {
                    throw UpdaterError.message("Built bundle not found at \(builtApp)")
                }

                let currentBundle = Bundle.main.bundlePath
                let destApp = currentBundle.hasSuffix(".app") ? currentBundle : "/Applications/SideTerm.app"
                let destParent = URL(fileURLWithPath: destApp).deletingLastPathComponent().path
                guard FileManager.default.isWritableFile(atPath: destParent) else {
                    throw UpdaterError.message(
                        "Cannot write to \(destParent). Move SideTerm.app to /Applications or a user-writable folder and try again."
                    )
                }

                self.state = .updating(stage: "Installing & relaunching…")
                try await self.launchRelaunchHelper(sourceApp: builtApp, destApp: destApp)
                NSApp.terminate(nil)
            } catch {
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Remote Lookup

    private struct GitHubCommitResponse: Decodable {
        let sha: String
        let commit: CommitDetail

        struct CommitDetail: Decodable {
            let message: String
        }
    }

    private func fetchLatestRemoteCommit() async throws -> UpdateInfo {
        do {
            var request = URLRequest(url: Self.latestCommitAPIURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 15
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("SideTerm", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw UpdaterError.message("GitHub API returned non-200 status")
            }

            let decoded = try JSONDecoder().decode(GitHubCommitResponse.self, from: data)
            let sha = decoded.sha.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sha.isEmpty else {
                throw UpdaterError.message("GitHub API returned an empty commit SHA")
            }
            let firstLine = decoded.commit.message
                .components(separatedBy: .newlines)
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let message = firstLine.isEmpty ? "New commit on main" : firstLine
            return UpdateInfo(sha: sha, shortSHA: String(sha.prefix(7)), message: message)
        } catch {
            // Fallback to `git ls-remote` in case GitHub unauthenticated API rate-limit is reached.
            let result = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "ls-remote", Self.repoURLString, "refs/heads/main"]
            )
            let firstLine = result.output
                .components(separatedBy: .newlines)
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sha = firstLine.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            guard sha.count >= 7 else {
                throw UpdaterError.message("Unable to check GitHub for updates: \(error.localizedDescription)")
            }
            return UpdateInfo(sha: sha, shortSHA: String(sha.prefix(7)), message: "New commit on main")
        }
    }

    private func resolveCurrentSHA(bundledSHA: String?, candidateRepos: [String]) async -> String? {
        if let bundledSHA, !bundledSHA.isEmpty {
            return bundledSHA
        }

        for dir in candidateRepos {
            let gitDir = URL(fileURLWithPath: dir).appendingPathComponent(".git").path
            guard FileManager.default.fileExists(atPath: gitDir) else { continue }
            if let result = try? await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", dir, "rev-parse", "HEAD"]
            ) {
                let sha = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sha.isEmpty {
                    return sha
                }
            }
        }
        return nil
    }

    // MARK: - Repository Management & Relaunch

    private func candidateSourceDirectories() -> [String] {
        var dirs: [String] = []
        if let bundledSourceDir {
            dirs.append(bundledSourceDir)
        }
        let defaultClone = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("SideTerm")
            .path
        if !dirs.contains(defaultClone) {
            dirs.append(defaultClone)
        }
        return dirs
    }

    private func managedRepoDirectory() throws -> String {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw UpdaterError.message("Could not locate Application Support directory")
        }
        let parent = appSupport.appendingPathComponent("SideTerm", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        return parent.appendingPathComponent("repo", isDirectory: true).path
    }

    private func prepareRepository(candidates: [String]) async throws -> (repoDir: String, isManagedCache: Bool) {
        let fm = FileManager.default
        for dir in candidates {
            let gitPath = URL(fileURLWithPath: dir).appendingPathComponent(".git").path
            let packagePath = URL(fileURLWithPath: dir).appendingPathComponent("Package.swift").path
            guard fm.fileExists(atPath: gitPath), fm.fileExists(atPath: packagePath) else { continue }

            if let status = try? await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", dir, "status", "--porcelain"]
            ), status.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (dir, false)
            }
        }

        let managed = try await ensureManagedRepoCloned()
        return (managed, true)
    }

    private func ensureManagedRepoCloned() async throws -> String {
        let managedDir = try managedRepoDirectory()
        let gitPath = URL(fileURLWithPath: managedDir).appendingPathComponent(".git").path
        if !FileManager.default.fileExists(atPath: gitPath) {
            if FileManager.default.fileExists(atPath: managedDir) {
                try FileManager.default.removeItem(atPath: managedDir)
            }
            state = .updating(stage: "Cloning SideTerm repository…")
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "clone", "--branch", "main", Self.repoURLString, managedDir]
            )
        }
        return managedDir
    }

    private func pullLatestMain(repoDir: String, isManagedCache: Bool) async throws -> String {
        if isManagedCache {
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", repoDir, "fetch", "origin", "main"]
            )
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", repoDir, "checkout", "-B", "main", "origin/main"]
            )
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", repoDir, "reset", "--hard", "origin/main"]
            )
            return repoDir
        }

        do {
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", repoDir, "fetch", "origin", "main"]
            )
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", repoDir, "checkout", "main"]
            )
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", repoDir, "pull", "--ff-only", "origin", "main"]
            )
            return repoDir
        } catch {
            // If the user's local checkout diverged or has an incompatible branch state,
            // fall back cleanly to the managed cache instead of modifying their working copy.
            let managed = try await ensureManagedRepoCloned()
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", managed, "fetch", "origin", "main"]
            )
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", managed, "checkout", "-B", "main", "origin/main"]
            )
            _ = try await Self.runCommand(
                executable: "/usr/bin/env",
                arguments: ["git", "-C", managed, "reset", "--hard", "origin/main"]
            )
            return managed
        }
    }

    private func launchRelaunchHelper(sourceApp: String, destApp: String) async throws {
        let scriptPath = "/tmp/sideterm-relaunch-\(UUID().uuidString).sh"
        let script = """
        #!/usr/bin/env bash
        set -euo pipefail
        OLD_PID="$1"
        SOURCE_APP="$2"
        DEST_APP="$3"

        for _ in $(seq 1 100); do
            if ! kill -0 "$OLD_PID" 2>/dev/null; then
                break
            fi
            sleep 0.1
        done
        sleep 0.2

        if [[ "$SOURCE_APP" != "$DEST_APP" ]]; then
            STAGING_APP="${DEST_APP}.updating"
            rm -rf "$STAGING_APP"
            cp -R "$SOURCE_APP" "$STAGING_APP"
            rm -rf "$DEST_APP"
            mv "$STAGING_APP" "$DEST_APP"
        fi

        open "$DEST_APP"
        rm -f "$0"
        """

        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let launchCmd = #"nohup /bin/bash "$1" "$2" "$3" "$4" >/tmp/sideterm-update.log 2>&1 </dev/null &"#
        _ = try await Self.runCommand(
            executable: "/bin/bash",
            arguments: ["-c", launchCmd, "_", scriptPath, pid, sourceApp, destApp]
        )
    }

    // MARK: - Process Runner

    private enum UpdaterError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let text):
                return text
            }
        }
    }

    private struct CommandOutput: Sendable {
        let output: String
    }

    private final class LockedBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var partialLine = ""

        func append(_ chunk: Data, onLine: (@Sendable (String) -> Void)?) {
            var completeLines: [String] = []
            lock.lock()
            data.append(chunk)
            if let onLine, let text = String(data: chunk, encoding: .utf8) {
                partialLine.append(text)
                while let newlineRange = partialLine.range(of: "\n") {
                    let line = String(partialLine[..<newlineRange.lowerBound])
                    partialLine.removeSubrange(..<newlineRange.upperBound)
                    if !line.isEmpty {
                        completeLines.append(line)
                    }
                }
            }
            lock.unlock()

            if let onLine {
                for line in completeLines {
                    onLine(line)
                }
            }
        }

        func drainRemaining(onLine: (@Sendable (String) -> Void)?) -> String {
            lock.lock()
            let remaining = partialLine
            partialLine = ""
            let fullString = String(data: data, encoding: .utf8) ?? ""
            lock.unlock()

            if let onLine, !remaining.isEmpty {
                onLine(remaining)
            }
            return fullString
        }
    }

    nonisolated private static func runCommand(
        executable: String,
        arguments: [String],
        workingDirectory: String? = nil,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> CommandOutput {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            if let workingDirectory {
                process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
            }

            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? ""
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                + (existingPath.isEmpty ? "" : ":\(existingPath)")
            env["GIT_TERMINAL_PROMPT"] = "0"
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let buffer = LockedBuffer()
            let readHandle = pipe.fileHandleForReading
            readHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                buffer.append(chunk, onLine: onOutputLine)
            }

            process.terminationHandler = { proc in
                readHandle.readabilityHandler = nil
                let trailing = readHandle.readDataToEndOfFile()
                if !trailing.isEmpty {
                    buffer.append(trailing, onLine: onOutputLine)
                }

                let output = buffer.drainRemaining(onLine: onOutputLine)
                if proc.terminationStatus == 0 {
                    continuation.resume(returning: CommandOutput(output: output))
                } else {
                    let tail = output
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .suffix(4)
                        .joined(separator: " | ")
                    let detail = tail.isEmpty ? "Command failed with exit code \(proc.terminationStatus)" : tail
                    continuation.resume(throwing: UpdaterError.message(detail))
                }
            }

            do {
                try process.run()
            } catch {
                readHandle.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
