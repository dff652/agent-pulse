import CryptoKit
import Foundation

// MARK: - App Update & GitHub Repo Models

public struct RepoMetaStatus: Codable, Equatable {
    public var stars: Int?
    public var repoUrl: String
    public var fetchedAt: String

    public init(stars: Int?, repoUrl: String = AppInfo.repoURL, fetchedAt: String = "") {
        self.stars = stars
        self.repoUrl = repoUrl
        self.fetchedAt = fetchedAt
    }

    enum CodingKeys: String, CodingKey {
        case stars
        case repoUrl = "repo_url"
        case fetchedAt = "fetched_at"
    }
}

public struct AppUpdateStatus: Codable, Equatable {
    /// "idle" | "checking" | "up_to_date" | "available" | "downloading" | "ready_to_install" | "installing" | "error"
    public var state: String
    public var currentVersion: String
    public var latestVersion: String?
    public var releaseName: String?
    public var releaseNotes: String?
    public var releaseUrl: String?
    public var publishedAt: String?
    public var isPrerelease: Bool
    public var hasUpdate: Bool
    public var assetName: String?
    public var assetUrl: String?
    public var assetSize: Int64?
    public var sha256Url: String?
    public var downloadProgress: Double
    public var downloadedZipPath: String?
    public var checkedAt: String?
    public var message: String?

    public init(
        state: String = "idle",
        currentVersion: String = AppInfo.version,
        latestVersion: String? = nil,
        releaseName: String? = nil,
        releaseNotes: String? = nil,
        releaseUrl: String? = nil,
        publishedAt: String? = nil,
        isPrerelease: Bool = false,
        hasUpdate: Bool = false,
        assetName: String? = nil,
        assetUrl: String? = nil,
        assetSize: Int64? = nil,
        sha256Url: String? = nil,
        downloadProgress: Double = 0,
        downloadedZipPath: String? = nil,
        checkedAt: String? = nil,
        message: String? = nil
    ) {
        self.state = state
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.releaseName = releaseName
        self.releaseNotes = releaseNotes
        self.releaseUrl = releaseUrl
        self.publishedAt = publishedAt
        self.isPrerelease = isPrerelease
        self.hasUpdate = hasUpdate
        self.assetName = assetName
        self.assetUrl = assetUrl
        self.assetSize = assetSize
        self.sha256Url = sha256Url
        self.downloadProgress = downloadProgress
        self.downloadedZipPath = downloadedZipPath
        self.checkedAt = checkedAt
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case state, message
        case currentVersion = "current_version"
        case latestVersion = "latest_version"
        case releaseName = "release_name"
        case releaseNotes = "release_notes"
        case releaseUrl = "release_url"
        case publishedAt = "published_at"
        case isPrerelease = "is_prerelease"
        case hasUpdate = "has_update"
        case assetName = "asset_name"
        case assetUrl = "asset_url"
        case assetSize = "asset_size"
        case sha256Url = "sha256_url"
        case downloadProgress = "download_progress"
        case downloadedZipPath = "downloaded_zip_path"
        case checkedAt = "checked_at"
    }
}

// MARK: - Pure SemVer / GitHub Release Parsing / SHA256 Helpers

public enum UpdateEngineHelpers {
    public struct SemVer: Equatable {
        public let major: Int
        public let minor: Int
        public let patch: Int
        public let prerelease: String?
    }

    public static func parseSemVer(_ raw: String) -> SemVer? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        guard !s.isEmpty else { return nil }
        // Strip build metadata (+...)
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        var pre: String? = nil
        if let dashIdx = s.firstIndex(of: "-") {
            pre = String(s[s.index(after: dashIdx)...])
            s = String(s[..<dashIdx])
        }
        let parts = s.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        let major = parts[0]
        let minor = parts.count > 1 ? parts[1] : 0
        let patch = parts.count > 2 ? parts[2] : 0
        return SemVer(major: major, minor: minor, patch: patch, prerelease: pre?.isEmpty == false ? pre : nil)
    }

    /// Returns -1 if a < b, 0 if equal, 1 if a > b.
    public static func compareSemVer(_ aRaw: String, _ bRaw: String) -> Int {
        guard let a = parseSemVer(aRaw), let b = parseSemVer(bRaw) else {
            return aRaw.compare(bRaw, options: .numeric).rawValue
        }
        if a.major != b.major { return a.major < b.major ? -1 : 1 }
        if a.minor != b.minor { return a.minor < b.minor ? -1 : 1 }
        if a.patch != b.patch { return a.patch < b.patch ? -1 : 1 }
        switch (a.prerelease, b.prerelease) {
        case (nil, nil): return 0
        case (nil, .some): return 1   // stable > prerelease
        case (.some, nil): return -1  // prerelease < stable
        case (.some(let ap), .some(let bp)):
            let cmp = ap.compare(bp, options: .numeric)
            if cmp == .orderedAscending { return -1 }
            if cmp == .orderedDescending { return 1 }
            return 0
        }
    }

    public static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    /// Applies an optional HTTPS mirror prefix (e.g. "https://ghproxy.net/") to a GitHub download URL.
    public static func applyDownloadMirror(url: String, mirrorPrefix: String) -> String {
        let trimmed = mirrorPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("https://") else { return url }
        if trimmed.contains("{url}") {
            return trimmed.replacingOccurrences(of: "{url}", with: url)
        }
        let base = trimmed.hasSuffix("/") ? trimmed : (trimmed + "/")
        return base + url
    }

    public static func parseGitHubReleases(
        data: Data,
        currentVersion: String = AppInfo.version,
        channel: String = "stable",
        nowString: String = ""
    ) -> AppUpdateStatus {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return AppUpdateStatus(
                state: "error",
                currentVersion: currentVersion,
                checkedAt: nowString,
                message: "Invalid GitHub Releases JSON payload"
            )
        }

        let allowPrerelease = (channel == "prerelease")
        let candidates = arr.filter { rel in
            let isDraft = (rel["draft"] as? Bool) ?? false
            let isPre = (rel["prerelease"] as? Bool) ?? false
            if isDraft { return false }
            if !allowPrerelease && isPre { return false }
            let tag = (rel["tag_name"] as? String) ?? ""
            return !tag.isEmpty
        }

        guard let best = candidates.max(by: { lhs, rhs in
            let lt = (lhs["tag_name"] as? String) ?? ""
            let rt = (rhs["tag_name"] as? String) ?? ""
            return compareSemVer(lt, rt) < 0
        }) else {
            return AppUpdateStatus(
                state: "up_to_date",
                currentVersion: currentVersion,
                latestVersion: currentVersion,
                releaseUrl: "\(AppInfo.repoURL)/releases",
                hasUpdate: false,
                checkedAt: nowString,
                message: "No published releases found yet"
            )
        }

        let tagName = (best["tag_name"] as? String) ?? ""
        let latestVer = normalizeVersion(tagName)
        let isPre = (best["prerelease"] as? Bool) ?? false
        let name = (best["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tagName
        let body = (best["body"] as? String) ?? ""
        let htmlUrl = (best["html_url"] as? String) ?? "\(AppInfo.repoURL)/releases/tag/\(tagName)"
        let publishedAt = (best["published_at"] as? String) ?? ""

        let assets = (best["assets"] as? [[String: Any]]) ?? []
        let zipAsset = assets.first(where: { a in
            let n = ((a["name"] as? String) ?? "").lowercased()
            return n.hasSuffix(".zip") && n.contains("universal")
        }) ?? assets.first(where: { a in
            let n = ((a["name"] as? String) ?? "").lowercased()
            return n.hasSuffix(".zip")
        })
        let shaAsset = assets.first(where: { a in
            let n = ((a["name"] as? String) ?? "").lowercased()
            return n.contains("sha256")
        })

        let hasUpdate = compareSemVer(currentVersion, latestVer) < 0
        return AppUpdateStatus(
            state: hasUpdate ? "available" : "up_to_date",
            currentVersion: currentVersion,
            latestVersion: latestVer,
            releaseName: name,
            releaseNotes: body,
            releaseUrl: htmlUrl,
            publishedAt: publishedAt,
            isPrerelease: isPre,
            hasUpdate: hasUpdate,
            assetName: zipAsset?["name"] as? String,
            assetUrl: zipAsset?["browser_download_url"] as? String,
            assetSize: (zipAsset?["size"] as? NSNumber)?.int64Value,
            sha256Url: shaAsset?["browser_download_url"] as? String,
            downloadProgress: 0,
            downloadedZipPath: nil,
            checkedAt: nowString,
            message: nil
        )
    }

    public static func parseSHA256Sums(_ text: String, filename: String) -> String? {
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0]).lowercased()
            var name = String(parts[1])
            if name.hasPrefix("*") { name.removeFirst() }
            if name == filename || URL(fileURLWithPath: name).lastPathComponent == filename {
                if hash.count == 64 {
                    return hash
                }
            }
        }
        return nil
    }

    public static func sha256Hex(fileURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Live GitHub Updater & Repo Meta Client

public final class AppUpdater {
    private let lock = NSLock()
    private var cachedStatus = AppUpdateStatus(state: "idle", currentVersion: AppInfo.version)
    private var releasesETag: String? = nil
    private var lastCheckDate: Date? = nil

    private var cachedRepoMeta = RepoMetaStatus(stars: nil, repoUrl: AppInfo.repoURL, fetchedAt: "")
    private var repoETag: String? = nil
    private var lastRepoFetchDate: Date? = nil

    private let cacheRoot: URL
    private let session: URLSession

    public init(cacheRoot: URL? = nil) {
        if let root = cacheRoot {
            self.cacheRoot = root
        } else {
            self.cacheRoot = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/io.agentpulse.desktop/updates")
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: cfg)
    }

    public func currentStatus() -> AppUpdateStatus {
        lock.lock()
        defer { lock.unlock() }
        return cachedStatus
    }

    private func nowISO() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: Date())
    }

    public func fetchRepoMeta(force: Bool = false) -> RepoMetaStatus {
        lock.lock()
        let cached = cachedRepoMeta
        let last = lastRepoFetchDate
        let etag = repoETag
        lock.unlock()

        if !force, let last = last, Date().timeIntervalSince(last) < 6 * 3600, cached.stars != nil {
            return cached
        }

        guard let url = URL(string: "https://api.github.com/repos/\(AppInfo.repoName)") else {
            return cached
        }
        var req = URLRequest(url: url)
        req.setValue("AgentPulse/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let etag = etag, !force {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let sem = DispatchSemaphore(value: 0)
        var result = cached
        let task = session.dataTask(with: req) { [weak self] data, resp, _ in
            defer { sem.signal() }
            guard let self = self, let http = resp as? HTTPURLResponse else { return }
            if http.statusCode == 304 {
                self.lock.lock()
                self.lastRepoFetchDate = Date()
                result = self.cachedRepoMeta
                self.lock.unlock()
                return
            }
            guard http.statusCode == 200,
                  let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            let stars = (obj["stargazers_count"] as? NSNumber)?.intValue
            let newMeta = RepoMetaStatus(stars: stars, repoUrl: AppInfo.repoURL, fetchedAt: self.nowISO())
            self.lock.lock()
            self.cachedRepoMeta = newMeta
            self.lastRepoFetchDate = Date()
            if let newTag = http.value(forHTTPHeaderField: "ETag") {
                self.repoETag = newTag
            }
            self.lock.unlock()
            result = newMeta
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 10)
        return result
    }

    public func checkForUpdates(settings: AppSettings, force: Bool = false) -> AppUpdateStatus {
        lock.lock()
        let prev = cachedStatus
        let last = lastCheckDate
        let etag = releasesETag
        lock.unlock()

        let minGap = TimeInterval(max(1, settings.updateCheckIntervalHours) * 3600)
        if !force, let last = last, Date().timeIntervalSince(last) < minGap, prev.state != "idle", prev.state != "error" {
            return prev
        }

        let checkedStamp = nowISO()
        guard let url = URL(string: "https://api.github.com/repos/\(AppInfo.repoName)/releases?per_page=15") else {
            return prev
        }
        var req = URLRequest(url: url)
        req.setValue("AgentPulse/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let etag = etag, !force {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let sem = DispatchSemaphore(value: 0)
        var out = prev
        let task = session.dataTask(with: req) { [weak self] data, resp, err in
            defer { sem.signal() }
            guard let self = self else { return }
            if let err = err {
                out = AppUpdateStatus(
                    state: "error",
                    currentVersion: AppInfo.version,
                    latestVersion: prev.latestVersion,
                    releaseUrl: prev.releaseUrl ?? "\(AppInfo.repoURL)/releases",
                    hasUpdate: prev.hasUpdate,
                    checkedAt: checkedStamp,
                    message: err.localizedDescription
                )
                return
            }
            guard let http = resp as? HTTPURLResponse else { return }
            if http.statusCode == 304 {
                var refreshed = prev
                refreshed.checkedAt = checkedStamp
                self.lock.lock()
                self.cachedStatus = refreshed
                self.lastCheckDate = Date()
                self.lock.unlock()
                out = refreshed
                return
            }
            if http.statusCode == 404 {
                out = AppUpdateStatus(
                    state: "up_to_date",
                    currentVersion: AppInfo.version,
                    latestVersion: AppInfo.version,
                    releaseUrl: "\(AppInfo.repoURL)/releases",
                    hasUpdate: false,
                    checkedAt: checkedStamp,
                    message: nil
                )
                self.lock.lock()
                self.cachedStatus = out
                self.lastCheckDate = Date()
                self.lock.unlock()
                return
            }
            guard http.statusCode == 200, let data = data else {
                out = AppUpdateStatus(
                    state: "error",
                    currentVersion: AppInfo.version,
                    latestVersion: prev.latestVersion,
                    releaseUrl: "\(AppInfo.repoURL)/releases",
                    hasUpdate: prev.hasUpdate,
                    checkedAt: checkedStamp,
                    message: "HTTP \(http.statusCode)"
                )
                return
            }

            var parsed = UpdateEngineHelpers.parseGitHubReleases(
                data: data,
                currentVersion: AppInfo.version,
                channel: settings.updateChannel,
                nowString: checkedStamp
            )

            // Preserve already-downloaded ready zip if matching latestVersion
            if parsed.hasUpdate,
               let lv = parsed.latestVersion,
               let assetName = parsed.assetName {
                let candidate = self.cacheRoot.appendingPathComponent(lv).appendingPathComponent(assetName)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    parsed.state = "ready_to_install"
                    parsed.downloadProgress = 1.0
                    parsed.downloadedZipPath = candidate.path
                }
            }

            self.lock.lock()
            self.cachedStatus = parsed
            self.lastCheckDate = Date()
            if let newTag = http.value(forHTTPHeaderField: "ETag") {
                self.releasesETag = newTag
            }
            self.lock.unlock()
            out = parsed
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 18)
        return out
    }

    public func downloadUpdate(settings: AppSettings, onProgress: ((AppUpdateStatus) -> Void)? = nil) -> AppUpdateStatus {
        var st = currentStatus()
        if !st.hasUpdate || st.assetUrl == nil {
            st = checkForUpdates(settings: settings, force: true)
        }
        guard st.hasUpdate,
              let rawAssetUrl = st.assetUrl,
              let assetName = st.assetName,
              let latestVer = st.latestVersion else {
            return st
        }

        let targetDir = cacheRoot.appendingPathComponent(latestVer)
        let targetFile = targetDir.appendingPathComponent(assetName)
        let fm = FileManager.default
        try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        // Check expected SHA256 if available
        var expectedSha: String? = nil
        if let rawShaUrl = st.sha256Url {
            let shaUrlStr = UpdateEngineHelpers.applyDownloadMirror(url: rawShaUrl, mirrorPrefix: settings.updateDownloadMirror)
            if let shaURL = URL(string: shaUrlStr), let shaData = fetchSync(url: shaURL),
               let shaText = String(data: shaData, encoding: .utf8) {
                expectedSha = UpdateEngineHelpers.parseSHA256Sums(shaText, filename: assetName)
            }
        }

        // Reuse already verified file if present
        if fm.fileExists(atPath: targetFile.path) {
            if let exp = expectedSha {
                if UpdateEngineHelpers.sha256Hex(fileURL: targetFile) == exp {
                    st.state = "ready_to_install"
                    st.downloadProgress = 1.0
                    st.downloadedZipPath = targetFile.path
                    st.message = nil
                    storeStatus(st)
                    onProgress?(st)
                    return st
                } else {
                    try? fm.removeItem(at: targetFile)
                }
            } else {
                st.state = "ready_to_install"
                st.downloadProgress = 1.0
                st.downloadedZipPath = targetFile.path
                st.message = nil
                storeStatus(st)
                onProgress?(st)
                return st
            }
        }

        st.state = "downloading"
        st.downloadProgress = 0.05
        st.message = nil
        storeStatus(st)
        onProgress?(st)

        let dlUrlStr = UpdateEngineHelpers.applyDownloadMirror(url: rawAssetUrl, mirrorPrefix: settings.updateDownloadMirror)
        guard let dlURL = URL(string: dlUrlStr) else {
            st.state = "error"
            st.message = "Invalid download URL"
            storeStatus(st)
            onProgress?(st)
            return st
        }

        var req = URLRequest(url: dlURL)
        req.setValue("AgentPulse/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        let sem = DispatchSemaphore(value: 0)
        var dlError: String? = nil
        let task = session.downloadTask(with: req) { tempURL, resp, err in
            defer { sem.signal() }
            if let err = err {
                dlError = err.localizedDescription
                return
            }
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                dlError = "HTTP \(http.statusCode)"
                return
            }
            guard let tempURL = tempURL else {
                dlError = "Empty download payload"
                return
            }
            do {
                if fm.fileExists(atPath: targetFile.path) {
                    try fm.removeItem(at: targetFile)
                }
                try fm.moveItem(at: tempURL, to: targetFile)
            } catch {
                dlError = error.localizedDescription
            }
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 240)

        if let dlError = dlError {
            st.state = "error"
            st.downloadProgress = 0
            st.message = dlError
            storeStatus(st)
            onProgress?(st)
            return st
        }

        // Verify SHA256 digest when provided by release
        if let exp = expectedSha {
            let actual = UpdateEngineHelpers.sha256Hex(fileURL: targetFile)
            if actual != exp {
                try? fm.removeItem(at: targetFile)
                st.state = "error"
                st.downloadProgress = 0
                st.downloadedZipPath = nil
                st.message = "SHA256 verification failed"
                storeStatus(st)
                onProgress?(st)
                return st
            }
        }

        st.state = "ready_to_install"
        st.downloadProgress = 1.0
        st.downloadedZipPath = targetFile.path
        st.message = nil
        storeStatus(st)
        onProgress?(st)
        return st
    }

    /// Unpacks verified update zip and launches a detached installer script that replaces /Applications/AgentPulse.app once this PID exits.
    public func prepareAndLaunchInstaller(zipPath: String, currentPID: Int32 = ProcessInfo.processInfo.processIdentifier) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: zipPath) else {
            return (false, "Update package not found")
        }

        let stageDir = cacheRoot.appendingPathComponent("stage-\(Int(Date().timeIntervalSince1970))")
        try? fm.removeItem(at: stageDir)
        do {
            try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        } catch {
            return (false, error.localizedDescription)
        }

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zipPath, stageDir.path]
        do {
            try unzip.run()
            unzip.waitUntilExit()
        } catch {
            return (false, error.localizedDescription)
        }
        guard unzip.terminationStatus == 0 else {
            return (false, "Failed to extract update archive")
        }

        let newApp = stageDir.appendingPathComponent("AgentPulse.app")
        let newExec = newApp.appendingPathComponent("Contents/MacOS/AgentPulseApp")
        guard fm.fileExists(atPath: newExec.path) else {
            return (false, "Archive missing AgentPulse.app")
        }

        let newCli = stageDir.appendingPathComponent("agent-pulse")
        let targetApp = "/Applications/AgentPulse.app"
        let targetCli = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agent-pulse").path
        let scriptPath = stageDir.appendingPathComponent("apply-update.sh")

        let script = """
        #!/bin/sh
        PID=\(currentPID)
        i=0
        while kill -0 "$PID" 2>/dev/null && [ $i -lt 40 ]; do
          sleep 0.25
          i=$((i + 1))
        done
        rm -rf "\(targetApp).old"
        if [ -d "\(targetApp)" ]; then
          mv "\(targetApp)" "\(targetApp).old" || exit 1
        fi
        if /usr/bin/ditto "\(newApp.path)" "\(targetApp)"; then
          rm -rf "\(targetApp).old"
          /usr/bin/xattr -dr com.apple.quarantine "\(targetApp)" 2>/dev/null || true
          if [ -f "\(newCli.path)" ]; then
            mkdir -p "$(dirname "\(targetCli)")"
            cp -f "\(newCli.path)" "\(targetCli)" && chmod 755 "\(targetCli)"
          fi
          /usr/bin/open -a "\(targetApp)"
        else
          if [ -d "\(targetApp).old" ]; then
            mv "\(targetApp).old" "\(targetApp)"
          fi
        fi
        rm -rf "\(stageDir.path)"
        """

        do {
            try script.write(to: scriptPath, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)
            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = [scriptPath.path]
            launcher.standardOutput = FileHandle.nullDevice
            launcher.standardError = FileHandle.nullDevice
            try launcher.run()
            return (true, "Installer launched")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private func storeStatus(_ st: AppUpdateStatus) {
        lock.lock()
        cachedStatus = st
        lock.unlock()
    }

    private func fetchSync(url: URL) -> Data? {
        var req = URLRequest(url: url)
        req.setValue("AgentPulse/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var out: Data? = nil
        let task = session.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                out = data
            }
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 15)
        return out
    }
}
