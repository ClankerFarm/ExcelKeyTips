import AppKit
import CryptoKit
import Security

/// GitHub Releases updater. Main-thread API; background work hops back to main.
final class Updater: NSObject, URLSessionTaskDelegate {
    static let repo = "ClankerFarm/ExcelKeyTips"
    /// Ed25519 public keys (raw 32 bytes, base64) an update zip may be signed with; listed in
    /// UpdateKeys.swift. Normally one; two only while a key is being rotated (SECURITY.md).
    static let publicKeys = updatePublicKeys
    /// UserDefaults key: when true, pre-releases (published from the `beta` branch) are offered as updates too.
    static let betaDefaultsKey = "betaUpdates"
    private static let keychainService = "com.jacber01.ExcelKeyTips.github"
    private static let keychainAccount = "token"
    private static let apiHost = "api.github.com"

    private(set) var updateAvailable = false
    /// "1.0.N" of the latest release found by the last successful check.
    private(set) var latestVersionString: String?
    /// Whether that release is a pre-release (beta).
    private(set) var latestIsBeta = false

    /// Beta channel: also offer GitHub pre-releases.
    var betaEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Updater.betaDefaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Updater.betaDefaultsKey)
            // Forget the cached result so the next menu open checks the new channel.
            lastCheck = nil
            updateAvailable = false
            latestVersionString = nil
            latestIsBeta = false
            zipAssetURL = nil
            shaAssetURL = nil
            sigAssetURL = nil
        }
    }
    private var zipAssetURL: URL?
    private var shaAssetURL: URL?
    private var sigAssetURL: URL?
    private var lastCheck: Date?
    private var isChecking = false
    private var isInstalling = false
    private var panel: NSPanel?
    private var statusLabel: NSTextField?
    /// Called on the main thread when `updateAvailable` may have changed.
    var onChange: (() -> Void)?

    private lazy var session: URLSession = {
        URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    }()

    /// Installed build number (CFBundleVersion).
    var localVersion: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    /// Installed version, from CFBundleShortVersionString ("1.1.0" or "1.1.0-beta.1").
    var localKey: VersionKey {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return VersionKey(tag: short) ?? VersionKey(major: 0, minor: 0, patch: localVersion, stable: true, beta: 0)
    }

    /// Release order: 1.0.14 < 1.1.0-beta.1 < 1.1.0-beta.2 < 1.1.0 < 1.1.1-beta.1.
    /// A beta is a test build of the *next* stable version, so the stable release with the same
    /// number is newer than every beta of it.
    struct VersionKey: Comparable {
        let major: Int
        let minor: Int
        let patch: Int
        let stable: Bool
        let beta: Int

        /// "v1.1.0", "1.1.0", "v1.1.0-beta.1"; any other suffix ("-perf.1") counts as a pre-release.
        init?(tag: String) {
            let body = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let sides = body.split(separator: "-", maxSplits: 1)
            let nums = sides[0].split(separator: ".").map { Int($0) }
            guard nums.count == 3, let maj = nums[0], let min = nums[1], let pat = nums[2] else { return nil }
            major = maj
            minor = min
            patch = pat
            if sides.count == 2 {
                stable = false
                beta = Int(sides[1].split(separator: ".").last ?? "") ?? 0
            } else {
                stable = true
                beta = 0
            }
        }

        init(major: Int, minor: Int, patch: Int, stable: Bool, beta: Int) {
            self.major = major
            self.minor = minor
            self.patch = patch
            self.stable = stable
            self.beta = beta
        }

        static func < (a: VersionKey, b: VersionKey) -> Bool {
            if (a.major, a.minor, a.patch) != (b.major, b.minor, b.patch) {
                return (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
            }
            if a.stable != b.stable { return !a.stable }
            return a.beta < b.beta
        }
    }

    /// "1.0.8", "1.0.9-beta.2", or "1.0.8 beta" for an older pre-release tagged without a suffix.
    static func displayName(tag: String, prerelease: Bool) -> String {
        let base = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return prerelease && !base.contains("-") ? "\(base) beta" : base
    }

    // MARK: Token (Keychain)

    private static func tokenQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: keychainAccount]
    }

    var hasToken: Bool { token() != nil }

    private func token() -> String? {
        var query = Updater.tokenQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    func saveToken(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        SecItemDelete(Updater.tokenQuery() as CFDictionary)
        var item = Updater.tokenQuery()
        item[kSecValueData as String] = data
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func removeToken() {
        SecItemDelete(Updater.tokenQuery() as CFDictionary)
    }

    // MARK: Requests

    private func makeRequest(url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ExcelKeyTips", forHTTPHeaderField: "User-Agent")
        if let token = token() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Drop the token when a redirect leaves api.github.com (S3 rejects a forwarded Authorization header).
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        var next = request
        if next.url?.host != Updater.apiHost {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }

    // MARK: Check

    /// Build number N from a tag like "v1.0.42", or "v1.0.42-perf.1" for a hand-made pre-release.
    static func buildNumber(fromTag tag: String) -> Int? {
        let parts = tag.split(separator: ".", maxSplits: 2)
        guard parts.count == 3 else { return nil }
        let digits = parts[2].prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    /// Stable channel: `releases/latest` (GitHub never returns a pre-release there); if it is not
    /// signed, installing it is refused with a message.
    /// Beta channel: the newest signed release of any kind from the release list.
    static func pickRelease(from json: Any, beta: Bool) -> [String: Any]? {
        if !beta { return json as? [String: Any] }
        let list = json as? [[String: Any]] ?? []
        return list
            .filter { ($0["draft"] as? Bool) != true && assetURL(named: sigAssetName, in: $0) != nil }
            .compactMap { r -> (VersionKey, [String: Any])? in
                VersionKey(tag: r["tag_name"] as? String ?? "").map { ($0, r) }
            }
            .max { $0.0 < $1.0 }?.1
    }

    func check(completion: @escaping (Bool, String?) -> Void) {
        let beta = betaEnabled
        let path = beta ? "releases?per_page=30" : "releases/latest"
        guard let url = URL(string: "https://api.github.com/repos/\(Updater.repo)/\(path)") else {
            completion(false, "Invalid update URL.")
            return
        }
        let hadToken = hasToken
        let request = makeRequest(url: url, accept: "application/vnd.github+json")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            var available = false
            var errorText: String?
            var tag: String?
            var isPrerelease = false
            var zipURL: URL?
            var shaURL: URL?
            var sigURL: URL?
            if let error = error {
                errorText = error.localizedDescription
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                if http.statusCode == 404 && !hadToken {
                    errorText = "The update repository is private. Add a GitHub token (menu \u{25B8} GitHub Token\u{2026}) or make the repository public."
                } else if http.statusCode == 404 {
                    errorText = "No release was found (HTTP 404). Check that the GitHub token can read the repository."
                } else {
                    errorText = "GitHub returned HTTP \(http.statusCode)."
                }
            } else if let data = data,
                      let parsed = try? JSONSerialization.jsonObject(with: data),
                      let json = Updater.pickRelease(from: parsed, beta: beta),
                      let tagName = json["tag_name"] as? String {
                tag = tagName
                isPrerelease = json["prerelease"] as? Bool ?? false
                zipURL = Updater.assetURL(named: Updater.zipAssetName, in: json)
                shaURL = Updater.assetURL(named: Updater.shaAssetName, in: json)
                sigURL = Updater.assetURL(named: Updater.sigAssetName, in: json)
                if let remote = VersionKey(tag: tagName), let local = self?.localKey {
                    available = remote > local
                } else {
                    errorText = "Unexpected release tag \"\(tagName)\"."
                }
            } else if data != nil, beta {
                errorText = "No releases were found."
            } else {
                errorText = "Could not read the release information."
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                // The channel was switched while this check ran: drop the stale result.
                if beta != self.betaEnabled {
                    completion(false, nil)
                    return
                }
                if errorText == nil, let tag = tag {
                    self.latestVersionString = Updater.displayName(tag: tag, prerelease: isPrerelease)
                    self.latestIsBeta = isPrerelease
                    self.zipAssetURL = zipURL
                    self.shaAssetURL = shaURL
                    self.sigAssetURL = sigURL
                    self.updateAvailable = available
                }
                completion(available, errorText)
            }
        }
        task.resume()
    }

    /// Menu-open check: at most once per 60 s; the result is cached in `updateAvailable`.
    func checkIfStale() {
        guard !isChecking, !isInstalling else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 60 { return }
        lastCheck = Date()
        isChecking = true
        check { [weak self] _, _ in
            guard let self = self else { return }
            self.isChecking = false
            self.onChange?()
        }
    }

    // MARK: Version picker (beta testers)

    struct Release {
        let tag: String
        let build: Int
        let key: VersionKey
        let prerelease: Bool
        let zipURL: URL
        let shaURL: URL
        let sigURL: URL
        /// "1.0.7", "1.0.9-beta.2", or "1.0.8 beta" for an older pre-release.
        var displayName: String { Updater.displayName(tag: tag, prerelease: prerelease) }
    }

    /// Releases that can be installed, newest first. Filled by `refreshReleasesIfStale()`.
    private(set) var releases: [Release] = []
    private var lastReleasesFetch: Date?
    private var isFetchingReleases = false

    /// Whether `release` is the build that is running now.
    func isInstalled(_ release: Release) -> Bool {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return release.tag == "v\(short)"
    }

    /// Fetch the release list (stable and pre-releases) at most once per 60 s; calls `onChange` when done.
    func refreshReleasesIfStale() {
        guard !isFetchingReleases else { return }
        if let last = lastReleasesFetch, Date().timeIntervalSince(last) < 60 { return }
        guard let url = URL(string: "https://api.github.com/repos/\(Updater.repo)/releases?per_page=30") else { return }
        isFetchingReleases = true
        let request = makeRequest(url: url, accept: "application/vnd.github+json")
        session.dataTask(with: request) { [weak self] data, response, _ in
            var found: [Release]?
            if (response as? HTTPURLResponse)?.statusCode == 200, let data = data,
               let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                found = Updater.installableReleases(from: list)
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isFetchingReleases = false
                if let found = found {
                    self.releases = found
                    self.lastReleasesFetch = Date()
                }
                self.onChange?()
            }
        }.resume()
    }

    /// The releases the version picker offers, newest first: not drafts, and with a zip, a
    /// checksum and a signature. Releases from before signing began are left out.
    static func installableReleases(from list: [[String: Any]]) -> [Release] {
        list.compactMap(release(from:))
            .sorted { $0.key != $1.key ? $0.key > $1.key : $0.tag > $1.tag }
    }

    private static func release(from json: [String: Any]) -> Release? {
        guard (json["draft"] as? Bool) != true,
              let tag = json["tag_name"] as? String,
              let build = buildNumber(fromTag: tag),
              let key = VersionKey(tag: tag),
              let zipURL = assetURL(named: zipAssetName, in: json),
              let shaURL = assetURL(named: shaAssetName, in: json),
              let sigURL = assetURL(named: sigAssetName, in: json) else { return nil }
        return Release(tag: tag, build: build, key: key, prerelease: json["prerelease"] as? Bool ?? false,
                       zipURL: zipURL, shaURL: shaURL, sigURL: sigURL)
    }

    static let zipAssetName = "ExcelKeyTips.zip"
    static let shaAssetName = "ExcelKeyTips.zip.sha256"
    static let sigAssetName = "ExcelKeyTips.zip.sig"

    /// API URL of the release asset called `name`, if the release has one.
    private static func assetURL(named name: String, in release: [String: Any]) -> URL? {
        for asset in release["assets"] as? [[String: Any]] ?? [] where asset["name"] as? String == name {
            if let text = asset["url"] as? String { return URL(string: text) }
        }
        return nil
    }

    // MARK: Signature

    /// Nil when `signature` (the .sig file, or nil if the release has none) is a valid signature
    /// of `zip` by one of `publicKeys`; otherwise the message shown to the user.
    static func signatureProblem(zip: Data, signature: Data?, publicKeys: [String] = Updater.publicKeys) -> String? {
        guard let signature = signature else {
            return "Update refused: the release is not signed, so the app cannot tell that it is genuine."
        }
        if publicKeys.contains(where: { UpdateSignature.verify(data: zip, signature: signature, publicKey: $0) }) {
            return nil
        }
        return "Update refused: the release's signature is not valid. The file may have been changed after it was published."
    }

    // MARK: Install

    func install() {
        install(version: latestVersionString, zipURL: zipAssetURL, shaURL: shaAssetURL, sigURL: sigAssetURL)
    }

    /// Install a specific release from the version picker (newer or older than the installed one).
    func install(release: Release) {
        install(version: release.displayName, zipURL: release.zipURL, shaURL: release.shaURL, sigURL: release.sigURL)
    }

    /// Download the zip, check its SHA-256, check its signature, then run install-update.sh.
    private func install(version: String?, zipURL: URL?, shaURL: URL?, sigURL: URL?) {
        guard !isInstalling else { return }
        guard let version = version, let zipURL = zipURL, let shaURL = shaURL else {
            showFailure("Update failed: the release has no ExcelKeyTips.zip and ExcelKeyTips.zip.sha256 assets.")
            return
        }
        guard let sigURL = sigURL else {
            showFailure(Updater.signatureProblem(zip: Data(), signature: nil) ?? "Update refused.")
            return
        }
        isInstalling = true
        showPanel(text: "Downloading update \(version)\u{2026}")

        let zipRequest = makeRequest(url: zipURL, accept: "application/octet-stream")
        let zipTask = session.downloadTask(with: zipRequest) { [weak self] tmp, response, error in
            // The temp file is deleted when this handler returns, so move it now.
            var movedZip: URL?
            var errorText: String?
            if let error = error {
                errorText = "Update failed: \(error.localizedDescription)"
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                errorText = "Update failed: download returned HTTP \(http.statusCode)."
            } else if let tmp = tmp {
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ExcelKeyTips-update-\(UUID().uuidString)", isDirectory: true)
                let dest = dir.appendingPathComponent("ExcelKeyTips.zip")
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    movedZip = dest
                } catch {
                    errorText = "Update failed: \(error.localizedDescription)"
                }
            } else {
                errorText = "Update failed: no file was downloaded."
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let zip = movedZip {
                    self.fetchChecksum(shaURL: shaURL, sigURL: sigURL, zip: zip)
                } else {
                    self.fail(errorText ?? "Update failed.")
                }
            }
        }
        zipTask.resume()
    }

    private func fetchChecksum(shaURL: URL, sigURL: URL, zip: URL) {
        let request = makeRequest(url: shaURL, accept: "application/octet-stream")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            var expected: String?
            var errorText: String?
            if let error = error {
                errorText = "Update failed: \(error.localizedDescription)"
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                errorText = "Update failed: checksum download returned HTTP \(http.statusCode)."
            } else if let data = data, let text = String(data: data, encoding: .utf8) {
                let head = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)).lowercased()
                if head.count == 64 { expected = head } else { errorText = "Update failed: checksum file is malformed." }
            } else {
                errorText = "Update failed: checksum file is unreadable."
            }
            var actual: String?
            if expected != nil, let zipData = try? Data(contentsOf: zip, options: .mappedIfSafe) {
                actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let errorText = errorText {
                    self.fail(errorText)
                } else if actual == nil || actual != expected {
                    self.fail("Update failed: checksum mismatch")
                } else {
                    self.fetchSignature(sigURL: sigURL, zip: zip)
                }
            }
        }
        task.resume()
    }

    private func fetchSignature(sigURL: URL, zip: URL) {
        statusLabel?.stringValue = "Checking signature\u{2026}"
        let request = makeRequest(url: sigURL, accept: "application/octet-stream")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            var problem: String?
            if let error = error {
                problem = "Update failed: \(error.localizedDescription)"
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                problem = "Update failed: signature download returned HTTP \(http.statusCode)."
            } else if let zipData = try? Data(contentsOf: zip, options: .mappedIfSafe) {
                problem = Updater.signatureProblem(zip: zipData, signature: data ?? Data())
            } else {
                problem = "Update failed: the downloaded file is unreadable."
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let problem = problem {
                    try? FileManager.default.removeItem(at: zip.deletingLastPathComponent())
                    self.fail(problem)
                } else {
                    self.runInstaller(zip: zip)
                }
            }
        }
        task.resume()
    }

    private func runInstaller(zip: URL) {
        statusLabel?.stringValue = "Installing\u{2026}"
        let logURL = Updater.logURL()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [(Bundle.main.resourcePath ?? "") + "/install-update.sh",
                             zip.path,
                             Bundle.main.bundlePath,
                             String(ProcessInfo.processInfo.processIdentifier)]
        process.standardInput = FileHandle.nullDevice
        if let log = Updater.openLog(at: logURL) {
            process.standardOutput = log
            process.standardError = log
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }
        process.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            DispatchQueue.main.async { self?.installFinished(status: status, logURL: logURL) }
        }
        do {
            try process.run()
        } catch {
            installFinished(status: -1, logURL: logURL)
        }
    }

    private static func logURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/ExcelKeyTips/update.log")
    }

    private static func openLog(at url: URL) -> FileHandle? {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? handle.seekToEnd()
        return handle
    }

    private func installFinished(status: Int32, logURL: URL) {
        if status != 0 {
            closePanel()
            isInstalling = false
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Update failed"
            alert.informativeText = "See update.log for details."
            alert.addButton(withTitle: "Open Log")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(logURL)
            }
            return
        }
        // Success normally kills this app (the script relaunches it). If we are still alive, quit ourselves.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.statusLabel?.stringValue = "Update installed \u{2014} relaunching"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
        }
    }

    private func fail(_ message: String) {
        closePanel()
        isInstalling = false
        showFailure(message)
    }

    private func showFailure(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    // MARK: Panel

    private func showPanel(text: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 90),
                            styleMask: [.titled, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = "ExcelKeyTips"
        panel.level = .floating
        panel.isReleasedWhenClosed = false

        let spinner = NSProgressIndicator(frame: NSRect(x: 16, y: 34, width: 24, height: 24))
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)

        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 52, y: 20, width: 232, height: 48)
        statusLabel = label

        panel.contentView?.addSubview(spinner)
        panel.contentView?.addSubview(label)
        panel.center()
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func closePanel() {
        panel?.close()
        panel = nil
        statusLabel = nil
    }
}
