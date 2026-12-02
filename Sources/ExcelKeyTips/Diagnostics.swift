import AppKit
import ApplicationServices

final class Diagnostics {
    static let shared = Diagnostics()

    private(set) var isRecording = false
    private var header: [String] = []
    private var buffer: [String] = []
    private var dumpLines: [String]?
    private var dumpProvider: (() -> pid_t?)?
    private var dumpRequestUsed = false
    private var dumpInFlight = false
    private var stopRequested = false
    private var generation = 0
    private var stopWorkItem: DispatchWorkItem?
    private var dumpWorkItem: DispatchWorkItem?
    private var isAuto = false
    private var autoFilesWritten = 0
    private var autoCheckWork: DispatchWorkItem?

    /// Builds the header lines (set by AppDelegate). Used by recordings, auto-sessions and status.txt.
    var headerProvider: (() -> [String])?

    var autoEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "autoDiag") }
        set { UserDefaults.standard.set(newValue, forKey: "autoDiag") }
    }

    /// True only for a user-started recording (not a silent auto-session).
    var isManualRecording: Bool { isRecording && !isAuto }

    private init() {}

    var directory: URL {
        if let path = Bundle.main.object(forInfoDictionaryKey: "EKTDiagnosticsDir") as? String {
            let configured = URL(fileURLWithPath: path, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: configured, withIntermediateDirectories: true)
                return configured
            } catch {
                NSLog("ExcelKeyTips: could not create diagnostics directory %@: %@", path, error.localizedDescription)
            }
        }

        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/ExcelKeyTips", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        } catch {
            NSLog("ExcelKeyTips: could not create diagnostics directory %@: %@", fallback.path, error.localizedDescription)
        }
        return fallback
    }

    func log(_ msg: @autoclosure () -> String) {
        guard isRecording else { return }
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - recordingStart) * 1000)
        buffer.append("[+\(elapsed)ms] \(msg())")
    }

    func arm(header: [String], dumpProvider: @escaping () -> pid_t?) {
        beginSession(header: header, dumpProvider: dumpProvider, auto: false)
    }

    private func beginSession(header: [String], dumpProvider: @escaping () -> pid_t?, auto: Bool) {
        generation += 1
        autoCheckWork?.cancel()
        autoCheckWork = nil
        isAuto = auto
        let currentGeneration = generation
        stopWorkItem?.cancel()
        dumpWorkItem?.cancel()
        recordingStart = ProcessInfo.processInfo.systemUptime
        self.header = header
        buffer.removeAll(keepingCapacity: true)
        dumpLines = nil
        self.dumpProvider = dumpProvider
        dumpRequestUsed = false
        dumpInFlight = false
        stopRequested = false
        isRecording = true

        let stop = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == currentGeneration else { return }
            if self.isAuto { self.discardAuto() } else { self.stop() }
        }
        stopWorkItem = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + (auto ? 10 : 30), execute: stop)
    }

    // MARK: Status file

    func writeStatus() {
        guard autoEnabled, let provider = headerProvider else { return }   // off unless diagnostics are switched on
        var lines = provider()
        lines.append("updated: \(ISO8601DateFormatter().string(from: Date()))")
        let file = directory.appendingPathComponent("status.txt")
        do {
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        } catch {
            NSLog("ExcelKeyTips: could not write status to %@: %@", file.path, error.localizedDescription)
        }
    }

    // MARK: Automatic sessions (main thread only)

    func autoBegin() {
        guard autoEnabled, !isRecording, autoFilesWritten < 5 else { return }
        beginSession(header: [], dumpProvider: { [weak self] in self?.autoPID() }, auto: true)
        log("auto-session started")
    }

    private func autoPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: ExcelMonitor.excelBundleID)
            .first?.processIdentifier
    }

    func autoTriggerMatched() {
        guard isRecording, isAuto, !stopRequested, autoCheckWork == nil else { return }
        // The matched session no longer needs the 10 s safety discard; the 2 s check decides its fate.
        stopWorkItem?.cancel()
        stopWorkItem = nil
        let currentGeneration = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == currentGeneration, self.isRecording, self.isAuto else { return }
            self.autoCheckWork = nil
            self.log("auto-session: no tips within 2.0 s of trigger match; saving")
            self.stop()
        }
        autoCheckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    func autoTipsShown() {
        guard isRecording, isAuto, !stopRequested else { return }
        discardAuto()
    }

    func autoScanWindowEnded(triggerMatched: Bool) {
        guard isRecording, isAuto, !stopRequested, !triggerMatched, autoCheckWork == nil else { return }
        discardAuto()
    }

    private func discardAuto() {
        generation += 1
        stopWorkItem?.cancel()
        stopWorkItem = nil
        dumpWorkItem?.cancel()
        dumpWorkItem = nil
        autoCheckWork?.cancel()
        autoCheckWork = nil
        buffer.removeAll(keepingCapacity: true)
        dumpLines = nil
        dumpProvider = nil
        dumpRequestUsed = false
        dumpInFlight = false
        stopRequested = false
        isAuto = false
        isRecording = false
    }

    func requestAXDump(after delay: TimeInterval) {
        guard isRecording, !dumpRequestUsed else { return }
        dumpRequestUsed = true
        let currentGeneration = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == currentGeneration, self.isRecording,
                  !self.dumpInFlight, self.dumpLines == nil,
                  let pid = self.dumpProvider?() else { return }
            self.beginDump(pid: pid, generation: currentGeneration)
        }
        dumpWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func stop() {
        guard isRecording else { return }
        stopRequested = true
        stopWorkItem?.cancel()
        stopWorkItem = nil
        dumpWorkItem?.cancel()
        dumpWorkItem = nil

        if dumpLines != nil {
            finishRecording()
        } else if dumpInFlight {
            return
        } else if let pid = dumpProvider?() {
            beginDump(pid: pid, generation: generation)
        } else {
            finishRecording()
        }
    }

    private var recordingStart: TimeInterval = 0

    private func beginDump(pid: pid_t, generation currentGeneration: Int) {
        guard isRecording, !dumpInFlight, dumpLines == nil else { return }
        dumpInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let lines = Self.makeAXDump(pid: pid)
            DispatchQueue.main.async {
                guard let self = self, self.generation == currentGeneration else { return }
                self.dumpInFlight = false
                self.dumpLines = lines
                if self.stopRequested { self.finishRecording() }
            }
        }
    }

    private func finishRecording() {
        guard isRecording else { return }
        var lines = header
        if lines.isEmpty, let provider = headerProvider { lines = provider() }
        lines.append("--- events ---")
        lines.append(contentsOf: buffer)
        lines.append("--- AX dump ---")
        lines.append(contentsOf: dumpLines ?? [])
        lines.append("END")

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let prefix = isAuto ? "diag-auto-" : "diag-"
        let file = directory.appendingPathComponent("\(prefix)\(formatter.string(from: Date())).txt")
        do {
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            NSLog("ExcelKeyTips: diagnostics written to %@", file.path)
        } catch {
            NSLog("ExcelKeyTips: could not write diagnostics to %@: %@", file.path, error.localizedDescription)
        }
        if isAuto { autoFilesWritten += 1 }
        isAuto = false
        isRecording = false
        stopRequested = false
        dumpProvider = nil
        stopWorkItem = nil
        dumpWorkItem = nil
        autoCheckWork = nil
    }

    private static func makeAXDump(pid: pid_t) -> [String] {
        let root = AX.appElement(pid: pid)
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var output: [String] = []
        var head = 0
        while head < queue.count && output.count < 800 {
            let (element, depth) = queue[head]
            head += 1
            let role = AX.role(element) ?? "?"
            let subrole = AX.string(element, kAXSubroleAttribute)
            let rawLabel = AX.label(element)
            let label = String(rawLabel.prefix(60))
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let frameText: String
            if let frame = AX.frame(element) {
                frameText = "\(Int(frame.origin.x.rounded())),\(Int(frame.origin.y.rounded())) \(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))"
            } else {
                frameText = "-"
            }
            let children = AX.children(element) ?? []
            let roleText = subrole.map { "\(role) \($0)" } ?? role
            output.append("\(String(repeating: "  ", count: depth))\(roleText) \"\(label)\" \(frameText) kids=\(children.count)")
            if depth < 8 && role != kAXMenuBarRole {
                let pendingCount = queue.count - head
                let room = max(0, 800 - output.count - pendingCount)
                queue.append(contentsOf: children.prefix(room).map { ($0, depth + 1) })
            }
        }
        return output
    }
}
