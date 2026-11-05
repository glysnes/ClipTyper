import Cocoa
import Carbon

// MARK: - Taster

final class Typer {
    private let lock = NSLock()
    private var _cancelled = false
    private let src = CGEventSource(stateID: .privateState)

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    func reset() { lock.lock(); _cancelled = false; lock.unlock() }

    func waitForModifierRelease(timeout: TimeInterval = 3) {
        let mask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if CGEventSource.flagsState(.combinedSessionState).intersection(mask).isEmpty { return }
            usleep(20_000)
        }
    }

    struct Options {
        var unicodeOnly = false
        var unicodeFallback = true
        var altGrAsCtrlAlt = false
        var delay: useconds_t = 12_000
    }

    /// Returnerer false hvis avbrutt
    func type(_ text: String, map: [Character: Stroke], _ o: Options) -> Bool {
        let space = Stroke(keyCode: CGKeyCode(kVK_Space))
        for ch in text {
            if isCancelled { return false }
            if ch == "\t" {
                press(Stroke(keyCode: CGKeyCode(kVK_Tab)), o)
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                press(Stroke(keyCode: CGKeyCode(kVK_Return)), o)
            } else if ch == " " && !o.unicodeOnly {
                press(space, o)
            } else if !o.unicodeOnly, let s = map[ch] {
                press(s, o)
                if s.dead { press(space, o) }
            } else if o.unicodeFallback {
                typeUnicode(String(ch), o.delay)
            }
        }
        return true
    }

    /// Syntetisk ⌘V
    func paste() {
        let lCmd = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x08)
        let v = CGKeyCode(kVK_ANSI_V)
        modifier(CGKeyCode(kVK_Command), flags: lCmd); usleep(10_000)
        key(v, down: true, flags: lCmd); usleep(10_000)
        key(v, down: false, flags: lCmd); usleep(10_000)
        modifier(CGKeyCode(kVK_Command), flags: [])
    }

    /// Syntetisk Enter (etter innliming)
    func pressReturn() { press(Stroke(keyCode: CGKeyCode(kVK_Return)), Options()) }

    private static let nonCoalesced = CGEventFlags(rawValue: 0x100)

    private func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return }
        e.flags = flags.union(Typer.nonCoalesced)
        e.post(tap: .cghidEventTap)
    }

    /// Modifikatortaster må sendes som flagsChanged – ellers ser ikke RDP-klienten dem
    private func modifier(_ code: CGKeyCode, flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true) else { return }
        e.type = .flagsChanged
        e.flags = flags.union(Typer.nonCoalesced)
        e.post(tap: .cghidEventTap)
    }

    private func press(_ s: Stroke, _ o: Options) {
        let d = o.delay
        // Generelt flagg + enhetsspesifikt bit (venstre/høyre tast)
        let lShift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x02)
        let lCtrl  = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01)
        let lAlt   = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x20)
        let rAlt   = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)

        var mods: [(CGKeyCode, CGEventFlags)] = []
        if s.shift { mods.append((CGKeyCode(kVK_Shift), lShift)) }
        if s.option { mods.append((CGKeyCode(kVK_Option), lAlt)) }
        if s.altGr {
            if o.altGrAsCtrlAlt {
                mods.append((CGKeyCode(kVK_Control), lCtrl))
                mods.append((CGKeyCode(kVK_Option), lAlt))
            } else {
                mods.append((CGKeyCode(kVK_RightOption), rAlt))
            }
        }

        var flags: CGEventFlags = []
        for (code, f) in mods {
            flags.formUnion(f)
            modifier(code, flags: flags); usleep(d)
        }
        key(s.keyCode, down: true, flags: flags); usleep(d)
        key(s.keyCode, down: false, flags: flags); usleep(d)
        for (code, f) in mods.reversed() {
            flags.subtract(f)
            modifier(code, flags: flags); usleep(d)
        }
    }

    private func typeUnicode(_ s: String, _ d: useconds_t) {
        var utf16 = Array(s.utf16)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
            e.flags = []
            e.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
            e.post(tap: .cghidEventTap)
            usleep(d)
        }
    }
}
