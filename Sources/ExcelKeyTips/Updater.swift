import AppKit
import CryptoKit
import Security

/// GitHub Releases updater. Main-thread API; background work hops back to main.
final class Updater: NSObject, URLSessionTaskDelegate {
    static let repo = "jacber01/ExcelKeyTips"
    private static let keychainService = "com.jacber01.ExcelKeyTips.github"
    private static let keychainAccount = "token"
    private static let apiHost = "api.github.com"

    private(set) var updateAvailable = false
    /// "1.0.N" of the latest release found by the last successful check.
    private(set) var latestVersionString: String?
    private var zipAssetURL: URL?
    private var shaAssetURL: URL?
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

    func check(completion: @escaping (Bool, String?) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest") else {
            completion(false, "Invalid update URL.")
            return
        }
        let hadToken = hasToken
        let request = makeRequest(url: url, accept: "application/vnd.github+json")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            var available = false
            var errorText: String?
            var tag: String?
            var zipURL: URL?
            var shaURL: URL?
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
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let tagName = json["tag_name"] as? String {
                tag = tagName
                let assets = json["assets"] as? [[String: Any]] ?? []
                for asset in assets {
                    guard let name = asset["name"] as? String,
                          let urlString = asset["url"] as? String,
                          let assetURL = URL(string: urlString) else { continue }
                    if name == "ExcelKeyTips.zip" { zipURL = assetURL }
                    if name == "ExcelKeyTips.zip.sha256" { shaURL = assetURL }
                }
                let suffix = tagName.split(separator: ".").last.map(String.init) ?? ""
                if let remote = Int(suffix) {
                    available = remote > (self?.localVersion ?? 0)
                } else {
                    errorText = "Unexpected release tag \"\(tagName)\"."
                }
            } else {
                errorText = "Could not read the release information."
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if errorText == nil, let tag = tag {
                    let n = tag.split(separator: ".").last.map(String.init) ?? ""
                    self.latestVersionString = "1.0.\(n)"
                    self.zipAssetURL = zipURL
                    self.shaAssetURL = shaURL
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

    // MARK: Install

    func install() {
        guard !isInstalling else { return }
        guard let version = latestVersionString, let zipURL = zipAssetURL, let shaURL = shaAssetURL else {
            showFailure("Update failed: the release has no ExcelKeyTips.zip and ExcelKeyTips.zip.sha256 assets.")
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
                    self.fetchChecksum(shaURL: shaURL, zip: zip)
                } else {
                    self.fail(errorText ?? "Update failed.")
                }
            }
        }
        zipTask.resume()
    }

    private func fetchChecksum(shaURL: URL, zip: URL) {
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
