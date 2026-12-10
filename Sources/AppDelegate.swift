import Cocoa
import Carbon
import ServiceManagement

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    let typer = Typer()
    let history = ClipboardHistory()
    let passwords = PasswordStore()
    let functions = FunctionStore()
    let picker = Picker()
    let updater = Updater()
    var passwordWindow: PasswordWindowController?
    var functionWindow: FunctionWindowController?
    let statusMenu = NSMenu()
    let historyMenu = NSMenu()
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
    /// På ISO-tastatur bytter Windows App om §- og <-tasten, så standard er å bytte tilbake
    var swapISO: Bool {
        get { defaults.object(forKey: "swapISO") as? Bool ?? (KBGetLayoutType(Int16(LMGetKbdType())) == kKeyboardISO) }
        set { defaults.set(newValue, forKey: "swapISO") }
    }
    var altGrAsCtrlAlt: Bool {
        get { defaults.bool(forKey: "altGrCtrlAlt") }
        set { defaults.set(newValue, forKey: "altGrCtrlAlt") }
    }
    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var persistHistory: Bool {
        get { defaults.object(forKey: "persistHistory") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "persistHistory") }
    }
    var clearAfter: Bool {
        get { defaults.bool(forKey: "clearAfter") }
        set { defaults.set(newValue, forKey: "clearAfter") }
    }

    func applicationWillTerminate(_ notification: Notification) { history.flush() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        showIdle()
        buildMenu()
        buildMainMenu()
        registerHotKeys()
        history.vault = persistHistory && HistoryVault.isAvailable ? HistoryVault() : nil
        history.restore()
        history.start()
        if !defaults.bool(forKey: "loginItemInitialized") {   // slås på ved første oppstart
            defaults.set(true, forKey: "loginItemInitialized")
            try? SMAppService.mainApp.register()
            buildMenu()
        }
        passwords.onPasswordSaved = { [weak self] pw in self?.forgetPassword(pw) }
        updater.onChange = { [weak self] in self?.buildMenu() }
        updater.start()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: Menylinje

    func showIdle() {
        statusItem.button?.title = ""
        statusItem.button?.image = NSImage(systemSymbolName: "bolt.shield.fill", accessibilityDescription: "ClipTyper")
            ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "ClipTyper")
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

    /// Fyller statusmenyen på nytt. Samme NSMenu gjenbrukes – en ny meny satt fra en menyhandling
    /// ble ikke tatt i bruk, så avkrysningene viste gammel verdi.
    func buildMenu() {
        let menu = statusMenu
        menu.removeAllItems()
        menu.autoenablesItems = false

        if let r = updater.available {
            menu.addItem(item("Installer ClipTyper \(r.version)…", #selector(installUpdate)))
            menu.addItem(.separator())
        }
        menu.addItem(item("Skriv utklippstavlen  (⌃⌥⌘V)", #selector(typeFromMenu)))
        menu.addItem(item("Send Ctrl+Alt+Delete til Remote Desktop", #selector(sendCtrlAltDelete),
                          enabled: frontmostIsRDP()))
        menu.addItem(item("Historikk  (⇧⌘V)", nil, enabled: false))
        let removeItem = NSMenuItem(title: "   Fjern element", action: nil, keyEquivalent: "")
        historyMenu.delegate = self
        removeItem.submenu = historyMenu
        menu.addItem(removeItem)
        menu.addItem(item("   Tøm historikken", #selector(clearHistory)))
        menu.addItem(item("   Husk etter omstart (kryptert)", #selector(togglePersistHistory),
                          on: persistHistory && HistoryVault.isAvailable, enabled: HistoryVault.isAvailable))
        menu.addItem(item("Passordliste  (⇧⌘B)", nil, enabled: false))
        menu.addItem(item("   Administrer…", #selector(showPasswords)))
        menu.addItem(item("Funksjoner  (⇧⌘X)", nil, enabled: false))
        menu.addItem(item("   Administrer…", #selector(showFunctions)))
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
        menu.addItem(item("Start ved innlogging", #selector(toggleLaunchAtLogin), on: launchAtLogin))
        menu.addItem(item(updater.checking ? "Ser etter oppdateringer…" : "Se etter oppdateringer…",
                          #selector(checkForUpdates), enabled: !updater.checking))
        menu.addItem(item("Versjon \(Updater.currentVersion)", nil, enabled: false))
        menu.addItem(.separator())
        menu.addItem(item("Esc avbryter skriving", nil, enabled: false))
        menu.addItem(item("Hold ⌥ ved slipp av ⇧⌘V/⇧⌘B/⇧⌘X for å skrive som tastetrykk", nil, enabled: false))
        menu.addItem(item("I Remote Desktop skrives det alltid – ⌥ limer inn", nil, enabled: false))
        menu.addItem(item("↩ under ⇧⌘B/⇧⌘X slår Enter etterpå av/på", nil, enabled: false))
        menu.addItem(item("U under ⇧⌘B skriver brukernavn ⇥ passord", nil, enabled: false))
        let quit = NSMenuItem(title: "Avslutt", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        menu.delegate = self
        if statusItem.menu !== menu { statusItem.menu = menu }
    }

    /// Usynlig hovedmeny – uten den virker ikke ⌘V/⌘C/⌘A i tekstfeltene
    func buildMainMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Rediger")
        edit.addItem(withTitle: "Angre", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Klipp ut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopier", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Lim inn", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Merk alt", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Lukk", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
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
    @objc func clearHistory() { history.clear() }
    @objc func togglePersistHistory() {
        persistHistory.toggle()
        history.vault = persistHistory ? HistoryVault() : nil   // av: lagret historikk slettes
    }

    @objc func toggleLaunchAtLogin() {
        do {
            if launchAtLogin { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            alert("Kunne ikke endre oppstart ved innlogging", error.localizedDescription)
        }
        buildMenu()
    }

    @objc func checkForUpdates() {
        updater.check { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.alert("Kunne ikke se etter oppdateringer", error)
            } else if self.updater.available == nil {
                self.alert("ClipTyper er oppdatert", "Versjon \(Updater.currentVersion) er den nyeste.")
            } else {
                self.installUpdate()
            }
        }
    }

    @objc func installUpdate() {
        guard let r = updater.available else { return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Installere ClipTyper \(r.version)?"
        a.informativeText = "Du har versjon \(Updater.currentVersion). ClipTyper lastes ned, byttes ut og startes på nytt."
        a.addButton(withTitle: "Installer")
        a.addButton(withTitle: "Se hva som er nytt")
        a.addButton(withTitle: "Senere")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            showTitle("⬇")
            updater.install(r) { [weak self] error in
                self?.showIdle()
                if let error = error { self?.alert("Oppdateringen feilet", error.localizedDescription) }
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(r.pageURL)
        default: break
        }
    }

    /// Undermenyen bygges hver gang den åpnes, så den alltid viser gjeldende historikk
    func menuNeedsUpdate(_ menu: NSMenu) {
        // Bygges på nytt ved hver åpning – innloggingsstatus oppdateres asynkront og kan endres i Systeminnstillinger
        if menu === statusMenu { buildMenu(); return }
        guard menu === historyMenu else { return }
        menu.removeAllItems()
        history.poll()
        if history.items.isEmpty { menu.addItem(item("Historikken er tom", nil, enabled: false)) }
        for clip in history.items {
            var title = clip.concealed ? "••••••" : clip.text
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ⏎ ")
            if title.count > 50 { title = String(title.prefix(50)) + "…" }
            let it = item(title, #selector(removeHistoryItem(_:)))
            it.representedObject = clip.text
            menu.addItem(it)
        }
    }

    @objc func removeHistoryItem(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String { history.remove(text: text) }
    }

    @objc func showPasswords() {
        if passwordWindow == nil { passwordWindow = PasswordWindowController(store: passwords) }
        passwordWindow?.present()
    }

    @objc func showFunctions() {
        if functionWindow == nil { functionWindow = FunctionWindowController(store: functions) }
        functionWindow?.present()
    }

    // MARK: Hurtigtaster

    func registerHotKeys() {
        let hk = HotKeys.shared
        hk.register(kVK_ANSI_V, cmdKey | optionKey | controlKey) { [weak self] in self?.start(countdown: 0) }
        hk.register(kVK_ANSI_V, cmdKey | shiftKey) { [weak self] in self?.pickHistory() }
        hk.register(kVK_ANSI_B, cmdKey | shiftKey) { [weak self] in self?.pickPassword() }
        hk.register(kVK_ANSI_X, cmdKey | shiftKey) { [weak self] in self?.pickFunction() }
    }

    // MARK: Bla-og-slipp

    func pickHistory() {
        if let kind = picker.activeKind {
            if kind == .history { picker.advance() }
            return
        }
        guard !busy else { return }
        history.poll()   // få med en kopiering fra de siste 0,3 s
        let items = history.items
        picker.begin(Picker.Session(
            kind: .history, title: "Historikk", count: items.count, typeByDefault: frontmostIsRDP(), target: target,
            label: { items[$0].concealed ? "••••••" : items[$0].text },
            detail: nil,
            enter: nil,
            code: true,
            hasUser: nil,
            commit: { [weak self] i, c in
                guard let self = self else { return }
                self.history.promote(items[i])
                self.deliver(items[i].text, secret: items[i].concealed, typeIt: c.typeIt, codeMode: c.code,
                             target: c.target)
            },
            save: { [weak self] i in self?.saveAsPassword(items[i].text) },
            saveFunction: { [weak self] i in
                guard !items[i].concealed else { NSSound.beep(); return }   // hemmeligheter hører ikke hjemme her
                self?.saveAsFunction(items[i].text)
            },
            remove: { [weak self] i in self?.history.remove(text: items[i].text) }))
    }

    func pickPassword() {
        if let kind = picker.activeKind {
            if kind == .passwords { picker.advance() }
            return
        }
        guard !busy else { return }
        let entries = passwords.entries
        picker.begin(Picker.Session(
            kind: .passwords, title: "Passord", count: entries.count, typeByDefault: frontmostIsRDP(), target: target,
            label: { entries[$0].alias },
            detail: nil,
            enter: { entries[$0].pressEnter },
            code: false,
            hasUser: { !entries[$0].username.isEmpty },
            commit: { [weak self] i, c in
                guard let self = self else { return }
                guard let pw = self.passwords.password(for: entries[i].id) else { NSSound.beep(); return }
                self.deliver(pw, secret: true, typeIt: c.typeIt, pressEnter: c.enter,
                             username: c.user ? entries[i].username : nil, target: c.target)
            },
            save: nil, saveFunction: nil, remove: nil))
    }

    func pickFunction() {
        if let kind = picker.activeKind {
            if kind == .functions { picker.advance() }
            return
        }
        guard !busy else { return }
        let entries = functions.entries
        picker.begin(Picker.Session(
            kind: .functions, title: "Funksjoner", count: entries.count, typeByDefault: frontmostIsRDP(), target: target,
            label: { entries[$0].name },
            detail: { entries[$0].command },
            enter: { entries[$0].pressEnter },
            code: false,   // kodemodus sender Esc, som tømmer linja i PowerShell
            hasUser: nil,
            commit: { [weak self] i, c in
                self?.deliver(entries[i].command, secret: false, typeIt: c.typeIt, pressEnter: c.enter,
                              transient: true, target: c.target)
            },
            save: nil, saveFunction: nil, remove: nil))
    }

    /// RDP-klienter synkroniserer ikke utklippstavlen før de får fokus, og overlayet tar aldri fokus –
    /// syntetisk ⌘V ville limt inn det gamle innholdet på den eksterne maskinen
    static let rdpClients: Set<String> = ["com.microsoft.rdc.macos", "com.microsoft.rdc.mac"]

    func frontmostIsRDP() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return Self.rdpClients.contains(id)
    }

    /// username: skrives/limes inn først, med Tab før teksten (innloggingsskjemaer)
    /// transient: holdes utenfor historikken, og utklippstavlen settes tilbake etterpå (funksjoner)
    func deliver(_ text: String, secret: Bool, typeIt: Bool, pressEnter: Bool = false, codeMode: Bool = false,
                 username: String? = nil, transient: Bool = false, target: Target? = nil) {
        guard ensureAccessibility() else { return }
        if typeIt {
            typeText(text, countdown: 0, secret: secret, clearClipboard: false, pressEnter: pressEnter,
                     codeMode: codeMode, username: username, target: target)
        } else {
            paste(text, secret: secret, pressEnter: pressEnter, username: username, transient: transient)
        }
    }

    /// Legger teksten på utklippstavlen og sender ⌘V. Hemmeligheter merkes og fjernes igjen etterpå.
    /// pressEnter: Enter sendes litt etter ⌘V, så mottakeren rekker å lime inn først.
    /// username: limes inn først, så Tab, så teksten. Mottakeren må rekke å lese utklippstavlen
    /// før den byttes til passordet, derav pausen etter første ⌘V.
    /// transient: ikke hemmelig, men skal verken i historikken eller bli liggende på utklippstavlen.
    func paste(_ text: String, secret: Bool, pressEnter: Bool = false, username: String? = nil,
               transient: Bool = false) {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem]? = secret || transient ? pb.pasteboardItems?.map { old in
            let copy = NSPasteboardItem()
            for t in old.types { if let d = old.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        } : nil

        /// Skriver til utklippstavlen og returnerer changeCount
        func put(_ s: String, conceal: Bool) -> Int {
            let item = NSPasteboardItem()
            item.setString(s, forType: .string)
            if conceal { item.setString("", forType: .concealed) }
            if conceal || transient { item.setString("", forType: .transient) }
            pb.clearContents()
            pb.writeObjects([item])
            return pb.changeCount
        }
        // Brukernavnet er ikke hemmelig, men skal heller ikke havne i historikken
        var ourChange = username.map { put($0, conceal: true) } ?? put(text, conceal: secret)

        let typer = self.typer
        DispatchQueue.global(qos: .userInitiated).async {
            typer.waitForModifierRelease(timeout: 0.5)
            if username != nil {
                typer.paste()
                usleep(200_000)
                typer.pressTab()
                usleep(useconds_t(Self.tabPauseSteps) * 50_000)
                ourChange = DispatchQueue.main.sync { put(text, conceal: secret) }
            }
            typer.paste()
            if pressEnter {
                usleep(150_000)
                typer.pressReturn()
            }
            guard let saved = saved else { return }
            let ourChange = ourChange
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard pb.changeCount == ourChange else { return }   // brukeren har kopiert noe nytt
                pb.clearContents()
                if !saved.isEmpty { pb.writeObjects(saved) }
            }
        }
    }

    /// Et passord som er lagt i passordlista skal ikke ligge igjen i historikken eller på utklippstavlen
    func forgetPassword(_ pw: String) {
        history.poll()   // ta med en kopiering som ikke er plukket opp ennå
        history.remove(text: pw)
        let pb = NSPasteboard.general
        if pb.string(forType: .string)?.trimmingCharacters(in: .newlines) == pw.trimmingCharacters(in: .newlines) {
            pb.clearContents()
        }
    }

    func saveAsPassword(_ text: String) {
        let previous = NSWorkspace.shared.frontmostApplication
        if let r = EntryPrompt.run(title: "Lagre i passordlista",
                                   info: "Gi elementet et alias. Det er bare aliaset som vises i ⇧⌘B-lista.",
                                   askPassword: nil) {
            let pw = text.trimmingCharacters(in: .newlines)
            if !passwords.add(alias: r.alias, username: r.username, password: pw, pressEnter: r.pressEnter) {
                alert("Kunne ikke lagre i Nøkkelring", "Passordet ble ikke lagret.")
            }
            passwordWindow?.reload()
        }
        previous?.activate()
    }

    func saveAsFunction(_ text: String) {
        let previous = NSWorkspace.shared.frontmostApplication
        if let r = FunctionPrompt.run(title: "Lagre som funksjon",
                                      info: "Gi kommandoen et navn. Navnet vises i ⇧⌘X-lista.",
                                      command: text.trimmingCharacters(in: .newlines)) {
            functions.add(name: r.name, command: r.command, pressEnter: r.pressEnter)
            functionWindow?.reload()
        }
        previous?.activate()
    }

    // MARK: Skriving

    @objc func typeFromMenu() { start(countdown: countdownSeconds) }

    /// Menylinjeappen tar ikke fokus, så RDP-klienten er fortsatt frontmost når menyvalget kjøres.
    /// Bare til RDP-klienter – på Mac-en selv har kombinasjonen ingen mening.
    @objc func sendCtrlAltDelete() {
        guard !busy, ensureAccessibility() else { return }
        guard frontmostIsRDP() else { NSSound.beep(); return }
        busy = true
        let typer = self.typer
        DispatchQueue.global(qos: .userInitiated).async {
            usleep(200_000)   // la menyen lukke seg
            typer.waitForModifierRelease()
            typer.ctrlAltDelete()
            DispatchQueue.main.async { self.busy = false }
        }
    }

    func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    func ensureAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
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
        return false
    }

    func start(countdown: Int) {
        guard !busy, picker.activeKind == nil, ensureAccessibility() else { return }
        guard let clip = NSPasteboard.general.string(forType: .string) else { NSSound.beep(); return }
        typeText(clip, countdown: countdown, secret: false, clearClipboard: clearAfter)
    }

    /// Bytter usynlige/typografiske varianter (hardt mellomrom, null-bredde-tegn,
    /// linjeskilletegn) med vanlige tegn, så de kan skrives på Windows-oppsett.
    static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD:
                continue                                   // null-bredde / myk bindestrek
            case 0x00A0, 0x2000...0x200A, 0x202F, 0x205F, 0x3000:
                out.append(" ")                            // ulike mellomrom
            case 0x2028, 0x2029, 0x0085, 0x000B, 0x000C:
                out.append("\n")                           // linje-/avsnittsskille
            default:
                out.append(u)
            }
        }
        return String(out)
    }

    /// Viser usynlige tegn som U+XXXX i feilmeldinger
    static func describe(_ chars: Set<Character>) -> String {
        chars.map { ch -> String in
            let visible = ch.unicodeScalars.allSatisfy {
                !$0.properties.isWhitespace && $0.properties.generalCategory != .control
                    && $0.properties.generalCategory != .format
            }
            return visible ? String(ch)
                : ch.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined()
        }.sorted().joined(separator: " ")
    }

    /// Pause etter Tab mellom brukernavn og passord, i steg på 50 ms (400 ms)
    static let tabPauseSteps = 8

    /// secret: feilmeldinger skal ikke avsløre innholdet.
    /// pressEnter: Enter til slutt – bare hvis hele teksten ble skrevet (ikke avbrutt med Esc).
    /// codeMode: nøytraliser auto-innrykk og autofullføring ved linjeskift (se `Typer.codeNewline`).
    /// username: skrives først, med Tab mellom brukernavn og tekst.
    func typeText(_ raw: String, countdown: Int, secret: Bool, clearClipboard: Bool, pressEnter: Bool = false,
                  codeMode: Bool = false, username: String? = nil, target: Target? = nil) {
        guard !busy else { return }
        let text = Self.normalize(raw).trimmingCharacters(in: .newlines)
        guard !text.isEmpty else { NSSound.beep(); return }
        let user = username.map(Self.normalize)

        let tgt = target ?? self.target
        let map = tgt == .mac ? MacKeyMap.build() : WinKeyMap.build(tgt, swapISO: swapISO)

        var opts = Typer.Options()
        opts.unicodeOnly = tgt == .mac && unicodeOnly
        opts.unicodeFallback = tgt == .mac
        opts.altGrAsCtrlAlt = altGrAsCtrlAlt
        opts.delay = useconds_t(delayMs * 1000)
        opts.codeMode = codeMode
        opts.macTarget = tgt == .mac

        if tgt != .mac {
            let special: Set<Character> = [" ", "\t", "\n", "\r", "\r\n"]
            let missing = Set(((user ?? "") + text).filter { !special.contains($0) && map[$0] == nil })
            if !missing.isEmpty {
                alert("Kan ikke skrive alle tegnene", secret
                      ? "Teksten inneholder tegn som ikke finnes på valgt tastaturoppsett."
                      : "Disse tegnene finnes ikke på valgt tastaturoppsett: \(Self.describe(missing))")
                return
            }
        }

        busy = true
        typer.reset()
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            // Kodemodus sender selv Esc – de er merket og skal ikke avbryte
            guard e.keyCode == UInt16(kVK_Escape),
                  e.cgEvent?.getIntegerValueField(.eventSourceUserData) != Typer.marker else { return }
            self?.typer.cancel()
        }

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
                if let user = user {
                    ok = typer.type(user + "\t", map: map, opts)
                    // Innloggingsskjemaer (særlig over RDP) bruker litt tid på å flytte fokus –
                    // uten pausen forsvinner første tegn i passordet
                    for _ in 0..<Self.tabPauseSteps where ok && !typer.isCancelled { usleep(50_000) }
                    ok = ok && !typer.isCancelled
                } else {
                    ok = true
                }
                if ok { ok = typer.type(text, map: map, opts) }
                if ok && pressEnter {
                    usleep(100_000)
                    ok = typer.type("\n", map: map, opts)
                }
            }

            DispatchQueue.main.async {
                if ok && clearClipboard { NSPasteboard.general.clearContents() }
                if !ok { NSSound.beep() }
                if let m = self.escMonitor { NSEvent.removeMonitor(m); self.escMonitor = nil }
                self.showIdle()
                self.busy = false
            }
        }
    }
}
