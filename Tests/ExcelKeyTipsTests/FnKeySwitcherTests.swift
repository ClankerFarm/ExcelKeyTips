import Foundation
import Testing
@testable import ExcelKeyTips

// The fn key swap, against a fake keyboard and a throwaway UserDefaults suite.

private final class FakeKeyboard: FnKeyHardware {
    var mode: FnKeyMode?
    var writable = true
    var writes: [FnKeyMode] = []
    init(_ mode: FnKeyMode?) { self.mode = mode }
    func read() -> FnKeyMode? { mode }
    func write(_ mode: FnKeyMode) -> Bool {
        guard writable else { return false }
        writes.append(mode)
        self.mode = mode
        return true
    }
}

private func freshDefaults() -> UserDefaults {
    let name = "FnKeySwitcherTests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

private let excel = ExcelMonitor.excelBundleID
private let other = "com.example.Other"

@Test func offByDefaultAndLeavesKeysAlone() {
    let kb = FakeKeyboard(.media)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    #expect(!s.enabled)
    s.appActivated(bundleID: excel)
    #expect(kb.writes.isEmpty)
}

@Test(arguments: [FnKeyMode.media, .function])
func swapsInExcelAndRestoresElsewhere(_ start: FnKeyMode) {
    let kb = FakeKeyboard(start)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    #expect(kb.mode == start.opposite)
    #expect(s.isSwapped)
    s.appActivated(bundleID: excel) // activating Excel again changes nothing
    #expect(kb.writes == [start.opposite])
    s.appActivated(bundleID: other)
    #expect(kb.mode == start)
    #expect(!s.isSwapped)
}

@Test func turningOffInExcelRestores() {
    let kb = FakeKeyboard(.media)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    s.setEnabled(false)
    #expect(kb.mode == .media)
}

@Test func turningOnWhileExcelIsFrontSwapsAtOnce() {
    let kb = FakeKeyboard(.media)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.appActivated(bundleID: excel)
    s.setEnabled(true)
    #expect(kb.mode == .function)
}

@Test func stopRestores() {
    let kb = FakeKeyboard(.function)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    s.stop()
    #expect(kb.mode == .function)
}

@Test func sessionSwitchRestoresAndComesBack() {
    let kb = FakeKeyboard(.media)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    s.setSessionActive(false)
    #expect(kb.mode == .media)
    s.setSessionActive(true)
    #expect(kb.mode == .function)
}

@Test func killedRunIsUndoneAtNextLaunch() {
    let defaults = freshDefaults()
    let kb = FakeKeyboard(.media)
    let first = FnKeySwitcher(hardware: kb, defaults: defaults)
    first.setEnabled(true)
    first.appActivated(bundleID: excel)
    #expect(kb.mode == .function)
    // No stop(): the app was killed. The next launch restores the user's setting.
    let second = FnKeySwitcher(hardware: kb, defaults: defaults)
    #expect(second.enabled)
    second.recover()
    #expect(kb.mode == .media)
    #expect(!second.isSwapped)
}

@Test func unreadableModeChangesNothing() {
    let kb = FakeKeyboard(nil)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    #expect(kb.writes.isEmpty)
    #expect(!s.isSwapped)
}

@Test func failedWriteIsNotRecordedAsSwapped() {
    let kb = FakeKeyboard(.media)
    kb.writable = false
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    #expect(!s.isSwapped)
}

@Test func failedRestoreIsRetried() {
    let kb = FakeKeyboard(.media)
    let s = FnKeySwitcher(hardware: kb, defaults: freshDefaults())
    s.setEnabled(true)
    s.appActivated(bundleID: excel)
    kb.writable = false
    s.appActivated(bundleID: other)
    #expect(s.isSwapped) // still owed
    kb.writable = true
    s.appActivated(bundleID: other)
    #expect(kb.mode == .media)
    #expect(!s.isSwapped)
}
