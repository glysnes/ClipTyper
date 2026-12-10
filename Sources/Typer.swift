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
        var codeMode = false      // nøytraliser auto-innrykk etter hvert linjeskift
        var macTarget = false     // Mac-redigerere: ⇧⌘← i stedet for ⇧Home, og ingen Esc
    }

    /// Settes på alle syntetiske hendelser, så Esc-overvåkingen kan skille dem fra brukerens Esc
    static let marker: Int64 = 0x436C_7054   // "ClpT"


    /// Returnerer false hvis avbrutt
    func type(_ text: String, map: [Character: Stroke], _ o: Options) -> Bool {
        let space = Stroke(keyCode: CGKeyCode(kVK_Space))
        for ch in text {
            if isCancelled { return false }
            if ch == "\t" {
                press(Stroke(keyCode: CGKeyCode(kVK_Tab)), o)
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                if o.codeMode { codeNewline(o) } else { press(Stroke(keyCode: CGKeyCode(kVK_Return)), o) }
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

    /// Linjeskift i kode-editorer (SSMS, Visual Studio o.l.):
    /// 1. Esc lukker en eventuell autofullføringsliste – ellers bruker den opp Enter (linjeskiftet forsvinner).
    /// 2. Etter Enter merkes auto-innrykket (⇧Home), erstattes med ett mellomrom og slettes,
    ///    så markøren står i kolonne 0 og linjens eget innrykk kan skrives som det er.
    ///    Mellomrom + ⌫ i stedet for bare ⌫, så linjeskiftet ikke slettes når det ikke var noe innrykk.
    private func codeNewline(_ o: Options) {
        if !o.macTarget {
            press(Stroke(keyCode: CGKeyCode(kVK_Escape)), o)
            usleep(20_000)
        }
        press(Stroke(keyCode: CGKeyCode(kVK_Return)), o)
        usleep(40_000)   // la editoren rykke inn før vi rydder
        let toLineStart = o.macTarget
            ? Stroke(keyCode: CGKeyCode(kVK_LeftArrow), shift: true, command: true)
            : Stroke(keyCode: CGKeyCode(kVK_Home), shift: true)
        press(toLineStart, o)
        press(Stroke(keyCode: CGKeyCode(kVK_Space)), o)
        press(Stroke(keyCode: CGKeyCode(kVK_Delete)), o)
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

    /// Syntetisk Ctrl+Alt+Delete. Fremover-slett (fn+⌫) blir Delete på Windows-siden;
    /// RDP-klienten videresender kombinasjonen, og serveren tolker den som Secure Attention Sequence.
    func ctrlAltDelete() {
        let lCtrl = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01)
        let lAlt  = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x20)
        let both  = lCtrl.union(lAlt)
        let del = CGKeyCode(kVK_ForwardDelete)
        modifier(CGKeyCode(kVK_Control), flags: lCtrl); usleep(30_000)
        modifier(CGKeyCode(kVK_Option), flags: both); usleep(30_000)
        key(del, down: true, flags: both); usleep(30_000)
        key(del, down: false, flags: both); usleep(30_000)
        modifier(CGKeyCode(kVK_Option), flags: lCtrl); usleep(30_000)
        modifier(CGKeyCode(kVK_Control), flags: [])
    }

    /// Syntetisk Enter (etter innliming)
    func pressReturn() { press(Stroke(keyCode: CGKeyCode(kVK_Return)), Options()) }

    /// Syntetisk Tab (mellom brukernavn og passord)
    func pressTab() { press(Stroke(keyCode: CGKeyCode(kVK_Tab)), Options()) }

    private static let nonCoalesced = CGEventFlags(rawValue: 0x100)

    private func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return }
        e.flags = flags.union(Typer.nonCoalesced)
        e.setIntegerValueField(.eventSourceUserData, value: Typer.marker)
        e.post(tap: .cghidEventTap)
    }

    /// Modifikatortaster må sendes som flagsChanged – ellers ser ikke RDP-klienten dem
    private func modifier(_ code: CGKeyCode, flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true) else { return }
        e.type = .flagsChanged
        e.flags = flags.union(Typer.nonCoalesced)
        e.setIntegerValueField(.eventSourceUserData, value: Typer.marker)
        e.post(tap: .cghidEventTap)
    }

    private func press(_ s: Stroke, _ o: Options) {
        let d = o.delay
        // Generelt flagg + enhetsspesifikt bit (venstre/høyre tast)
        let lShift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x02)
        let lCtrl  = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x01)
        let lAlt   = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x20)
        let rAlt   = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)
        let lCmd   = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x08)

        var mods: [(CGKeyCode, CGEventFlags)] = []
        if s.command { mods.append((CGKeyCode(kVK_Command), lCmd)) }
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
            e.setIntegerValueField(.eventSourceUserData, value: Typer.marker)
            e.post(tap: .cghidEventTap)
            usleep(d)
        }
    }
}
