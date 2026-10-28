// ClipTyper – taster innholdet på utklippstavlen som om du skrev det selv.
// Bygg med ./build.sh (krever Xcode Command Line Tools: xcode-select --install)

import Cocoa
import Carbon

// MARK: - Tastetrykk

struct Stroke {
    let keyCode: CGKeyCode
    var shift = false
    var option = false   // venstre Option (brukes for Mac-oppsett)
    var altGr = false    // AltGr på Windows (høyre Option, eller Ctrl+Alt)
    var dead = false     // død tast – må følges av mellomrom
}

enum Target: String {
    case mac, norwegian, us
}

// MARK: - Kart fra Mac-ens aktive tastaturoppsett (for Unicode-modus i Windows App)

enum MacKeyMap {
    static let keypad: Set<Int> = [65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]

    static func build() -> [Character: Stroke] {
        var result: [Character: Stroke] = [:]
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return result
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let kbdType = UInt32(LMGetKbdType())
        let combos: [(shift: Bool, option: Bool)] = [(false, false), (true, false), (false, true), (true, true)]

        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            guard let base = buf.baseAddress else { return }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)

            for combo in combos {
                var mods: UInt32 = 0
                if combo.shift { mods |= UInt32(shiftKey >> 8) }
                if combo.option { mods |= UInt32(optionKey >> 8) }

                for code in 0..<128 where !keypad.contains(code) {
                    var deadState: UInt32 = 0
                    var chars = [UniChar](repeating: 0, count: 8)
                    var len = 0
                    var status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods,
                                                kbdType, 0, &deadState, chars.count, &len, &chars)
                    guard status == noErr else { continue }

                    var isDead = false
                    if len == 0 && deadState != 0 {
                        status = UCKeyTranslate(layout, UInt16(kVK_Space), UInt16(kUCKeyActionDown), 0,
                                                kbdType, 0, &deadState, chars.count, &len, &chars)
                        guard status == noErr else { continue }
                        isDead = true
                    }
                    guard len == 1 else { continue }
                    let value = chars[0]
                    guard value >= 32, value != 127, let scalar = Unicode.Scalar(value) else { continue }

                    let ch = Character(scalar)
                    let stroke = Stroke(keyCode: CGKeyCode(code), shift: combo.shift, option: combo.option, dead: isDead)
                    if let existing = result[ch] {
                        if existing.dead && !isDead { result[ch] = stroke }
                    } else {
                        result[ch] = stroke
                    }
                }
            }
        }
        return result
    }
}

// MARK: - Kart for Windows-oppsett (for Scancode-modus i Windows App)
// Fysiske tasteposisjoner som Mac-tastkoder. Mellomrom i strengene = ingen tegn.

enum WinKeyMap {
    static let gravePos: CGKeyCode = 50   // tasten øverst til venstre
    static let isoPos: CGKeyCode = 10     // < > -tasten ved venstre Shift

    static func rows(swapISO: Bool) -> [[CGKeyCode]] {
        let g = swapISO ? isoPos : gravePos
        let i = swapISO ? gravePos : isoPos
        return [
            [g, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24],   // ` 1 2 3 4 5 6 7 8 9 0 - =
            [12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30],      // q w e r t y u i o p [ ]
            [0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39, 42],            // a s d f g h j k l ; ' \
            [i, 6, 7, 8, 9, 11, 45, 46, 43, 47, 44],               // <> z x c v b n m , . /
        ]
    }

    // (normal, shift, altgr) per rad
    static let usRows: [(String, String, String)] = [
        ("`1234567890-=", "~!@#$%^&*()_+", ""),
        ("qwertyuiop[]",  "QWERTYUIOP{}",  ""),
        ("asdfghjkl;'\\", "ASDFGHJKL:\"|", ""),
        (" zxcvbnm,./",   " ZXCVBNM<>?",   ""),
    ]
    static let usDead: Set<Character> = []

    static let noRows: [(String, String, String)] = [
        ("|1234567890+\\", "§!\"#¤%&/()=?`", "  @£$€ {[]} ´"),
        ("qwertyuiopå¨",   "QWERTYUIOPÅ^",   "  €        ~"),
        ("asdfghjkløæ'",   "ASDFGHJKLØÆ*",   ""),
        ("<zxcvbnm,.-",    ">ZXCVBNM;:_",    ""),
    ]
    static let noDead: Set<Character> = ["¨", "^", "~", "´", "`"]

    static func build(_ target: Target, swapISO: Bool) -> [Character: Stroke] {
        let table = target == .norwegian ? noRows : usRows
        let dead = target == .norwegian ? noDead : usDead
        let codes = rows(swapISO: swapISO)
        var result: [Character: Stroke] = [:]

        for (r, row) in table.enumerated() {
            let layers: [(String, Bool, Bool)] = [(row.0, false, false), (row.1, true, false), (row.2, false, true)]
            for (str, shift, altGr) in layers {
                for (idx, ch) in str.enumerated() where ch != " " && idx < codes[r].count {
                    if result[ch] != nil { continue }
                    result[ch] = Stroke(keyCode: codes[r][idx], shift: shift, altGr: altGr, dead: dead.contains(ch))
                }
            }
        }
        return result
    }
}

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

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    let typer = Typer()
    var hotKeyRef: EventHotKeyRef?
    var escMonitor: Any?
    var busy = false
    let defaults = UserDefaults.standard

    var delayMs: Int {
        get { defaults.object(forKey: "delayMs") as? Int ?? 12 }
        set { defaults.set(newValue, forKey: "delayMs") }
    }
    var countdownSeconds: Int {
        get { defaults.object(forKey: "countdown") as? Int ?? 2 }
        set { defaults.set(newValue, forKey: "countdown") }
    }
    var target: Target {
        get { Target(rawValue: defaults.string(forKey: "target") ?? "") ?? .norwegian }
        set { defaults.set(newValue.rawValue, forKey: "target") }
    }
    var unicodeOnly: Bool {
        get { defaults.bool(forKey: "unicodeOnly") }
        set { defaults.set(newValue, forKey: "unicodeOnly") }
    }
    var swapISO: Bool {
        get { defaults.bool(forKey: "swapISO") }
        set { defaults.set(newValue, forKey: "swapISO") }
    }
    var altGrAsCtrlAlt: Bool {
        get { defaults.bool(forKey: "altGrCtrlAlt") }
        set { defaults.set(newValue, forKey: "altGrCtrlAlt") }
    }
    var clearAfter: Bool {
        get { defaults.bool(forKey: "clearAfter") }
        set { defaults.set(newValue, forKey: "clearAfter") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        showIdle()
        buildMenu()
        registerHotKey()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: Menylinje

    func showIdle() {
        statusItem.button?.title = ""
        statusItem.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "ClipTyper")
    }

    func showTitle(_ t: String) {
        statusItem.button?.image = nil
        statusItem.button?.title = t
    }

    private func item(_ title: String, _ action: Selector?, tag: Int = 0, on: Bool = false, enabled: Bool = true) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        it.tag = tag
        it.state = on ? .on : .off
        it.isEnabled = enabled
        return it
    }

    func buildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(item("Skriv utklippstavlen  (⌃⌥⌘V)", #selector(typeFromMenu)))
        menu.addItem(.separator())

        menu.addItem(item("Oppsett på målmaskinen:", nil, enabled: false))
        menu.addItem(item("   Norsk  (Windows App: Scancode)", #selector(setTarget(_:)), tag: 1, on: target == .norwegian))
        menu.addItem(item("   Engelsk US  (Windows App: Scancode)", #selector(setTarget(_:)), tag: 2, on: target == .us))
        menu.addItem(item("   Som Mac-en  (Windows App: Unicode)", #selector(setTarget(_:)), tag: 0, on: target == .mac))
        menu.addItem(.separator())

        let delayItem = NSMenuItem(title: "Pause mellom taster", action: nil, keyEquivalent: "")
        let delayMenu = NSMenu()
        for ms in [5, 12, 25, 50] {
            delayMenu.addItem(item("\(ms) ms", #selector(setDelay(_:)), tag: ms, on: ms == delayMs))
        }
        delayItem.submenu = delayMenu
        menu.addItem(delayItem)

        let cdItem = NSMenuItem(title: "Nedtelling (fra meny)", action: nil, keyEquivalent: "")
        let cdMenu = NSMenu()
        for s in [1, 2, 3, 5] {
            cdMenu.addItem(item("\(s) sek", #selector(setCountdown(_:)), tag: s, on: s == countdownSeconds))
        }
        cdItem.submenu = cdMenu
        menu.addItem(cdItem)

        let advItem = NSMenuItem(title: "Avansert", action: nil, keyEquivalent: "")
        let adv = NSMenu()
        adv.autoenablesItems = false
        adv.addItem(item("Bytt §- og <-tasten", #selector(toggleSwapISO), on: swapISO, enabled: target != .mac))
        adv.addItem(item("AltGr som Ctrl+Alt", #selector(toggleAltGr), on: altGrAsCtrlAlt, enabled: target == .norwegian))
        adv.addItem(item("Send som ren Unicode-tekst", #selector(toggleUnicode), on: unicodeOnly, enabled: target == .mac))
        advItem.submenu = adv
        menu.addItem(advItem)

        menu.addItem(item("Tøm utklippstavlen etterpå", #selector(toggleClear), on: clearAfter))
        menu.addItem(.separator())
        menu.addItem(item("Esc avbryter skriving", nil, enabled: false))
        let quit = NSMenuItem(title: "Avslutt", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
    }

    @objc func setTarget(_ sender: NSMenuItem) {
        target = [0: Target.mac, 1: .norwegian, 2: .us][sender.tag] ?? .norwegian
        buildMenu()
    }
    @objc func setDelay(_ sender: NSMenuItem) { delayMs = sender.tag; buildMenu() }
    @objc func setCountdown(_ sender: NSMenuItem) { countdownSeconds = sender.tag; buildMenu() }
    @objc func toggleUnicode() { unicodeOnly.toggle(); buildMenu() }
    @objc func toggleSwapISO() { swapISO.toggle(); buildMenu() }
    @objc func toggleAltGr() { altGrAsCtrlAlt.toggle(); buildMenu() }
    @objc func toggleClear() { clearAfter.toggle(); buildMenu() }

    // MARK: Hurtigtast (⌃⌥⌘V)

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData = userData else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.start(countdown: 0) }
            return noErr
        }, 1, &spec, ptr, nil)

        let id = EventHotKeyID(signature: OSType(0x434C_5459), id: 1) // 'CLTY'
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey | optionKey | controlKey),
                            id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: Skriving

    @objc func typeFromMenu() { start(countdown: countdownSeconds) }

    func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    func start(countdown: Int) {
        guard !busy else { return }

        guard AXIsProcessTrusted() else {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "ClipTyper trenger Tilgjengelighet-tilgang"
            a.informativeText = "Gå til Systeminnstillinger → Personvern og sikkerhet → Tilgjengelighet og slå på ClipTyper."
            a.addButton(withTitle: "Åpne innstillinger")
            a.addButton(withTitle: "Avbryt")
            if a.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        guard let clip = NSPasteboard.general.string(forType: .string) else { NSSound.beep(); return }
        let text = clip.trimmingCharacters(in: .newlines)
        guard !text.isEmpty else { NSSound.beep(); return }

        let tgt = target
        let map = tgt == .mac ? MacKeyMap.build() : WinKeyMap.build(tgt, swapISO: swapISO)

        var opts = Typer.Options()
        opts.unicodeOnly = tgt == .mac && unicodeOnly
        opts.unicodeFallback = tgt == .mac
        opts.altGrAsCtrlAlt = altGrAsCtrlAlt
        opts.delay = useconds_t(delayMs * 1000)

        if tgt != .mac {
            let special: Set<Character> = [" ", "\t", "\n", "\r", "\r\n"]
            let missing = Set(text.filter { !special.contains($0) && map[$0] == nil })
            if !missing.isEmpty {
                alert("Kan ikke skrive alle tegnene",
                      "Disse tegnene finnes ikke på valgt tastaturoppsett: \(String(missing))")
                return
            }
        }

        busy = true
        typer.reset()
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == UInt16(kVK_Escape) { self?.typer.cancel() }
        }

        let clear = clearAfter
        let typer = self.typer

        DispatchQueue.global(qos: .userInitiated).async {
            if countdown > 0 {
                for i in stride(from: countdown, through: 1, by: -1) {
                    DispatchQueue.main.async { self.showTitle("\(i)") }
                    for _ in 0..<10 where !typer.isCancelled { usleep(100_000) }
                }
            }
            typer.waitForModifierRelease()
            usleep(150_000)

            var ok = false
            if !typer.isCancelled {
                DispatchQueue.main.async { self.showTitle("⌨︎…") }
                ok = typer.type(text, map: map, opts)
            }

            DispatchQueue.main.async {
                if ok && clear { NSPasteboard.general.clearContents() }
                if !ok { NSSound.beep() }
                if let m = self.escMonitor { NSEvent.removeMonitor(m); self.escMonitor = nil }
                self.showIdle()
                self.busy = false
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
