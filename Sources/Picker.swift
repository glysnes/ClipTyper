import Cocoa
import Carbon

// MARK: - Bla-og-slipp
// Mens ⇧⌘ holdes blar hvert trykk til neste element. Slipp = lim inn (eller tastetrykk i RDP-klienter).
// Er ⌥ trykket i løpet av økten byttes det om – ⌥ huskes, så det spiller ingen rolle om den slippes før ⇧⌘.
// I passordlista slår ↩ Enter-etterpå av/på for resten av økten, uansett hva som er valgt per passord,
// og U slår av/på «brukernavn ⇥ passord» for oppføringer som har brukernavn.
// I historikken slår K kodemodus av/på (gjelder bare når det skrives som tastetrykk): auto-innrykk og
// autofullføring i kode-editorer nøytraliseres ved hvert linjeskift.
// E bytter mellom norsk og engelsk (US) tastaturoppsett for denne økten (bare når det skrives som tastetrykk
// og valgt oppsett er et Windows-oppsett) – uten å endre innstillingen i menyen.
// Funksjonslista (⇧⌘X) virker som passordlista: navnet vises stort, kommandoen under, og ↩ overstyrer Enter.
// F i historikken lagrer elementet som funksjon.

final class Picker {
    enum Kind { case history, passwords, functions }

    struct Choice {
        let typeIt: Bool   // skriv som tastetrykk
        let enter: Bool    // trykk Enter etterpå
        let code: Bool     // kodemodus
        let user: Bool     // brukernavn + Tab før passordet
        let target: Target // tastaturoppsett å skrive med
    }

    struct Session {
        let kind: Kind
        let title: String
        let count: Int
        let typeByDefault: Bool                 // skriv som tastetrykk uten ⌥ (RDP-klient i forgrunnen)
        let target: Target                      // valgt tastaturoppsett i menyen
        let label: (Int) -> String              // det som vises i overlayet
        let detail: ((Int) -> String)?         // liten tekst under (kommandoen for funksjoner)
        let enter: ((Int) -> Bool)?             // Enter etterpå som standard for elementet (nil = ikke aktuelt)
        let code: Bool                          // K: kodemodus er aktuelt
        let hasUser: ((Int) -> Bool)?           // U: elementet har brukernavn (nil = ikke aktuelt)
        let commit: (Int, Choice) -> Void
        let save: ((Int) -> Void)?              // P: lagre i passordlista
        let saveFunction: ((Int) -> Void)?      // F: lagre som funksjon
        let remove: ((Int) -> Void)?            // ⌫: fjern fra lista
    }

    private var session: Session?
    private var order: [Int] = []   // gjenværende indekser i økten (⌫ fjerner herfra)
    private var index = 0
    private var optionSeen = false  // ⌥ er sett i løpet av økten
    private var typeIt: Bool { (session?.typeByDefault ?? false) != optionSeen }
    private var enterOverride: Bool?  // satt med ↩ – gjelder resten av økten
    private var codeMode = false      // satt med K
    private var userMode = false      // satt med U – gjelder resten av økten
    private var layoutSwapped = false // satt med E – norsk ⇄ engelsk for denne økten
    private var canSwapLayout: Bool { session.map { $0.target != .mac } ?? false }
    private var effectiveTarget: Target {
        guard let s = session else { return .norwegian }
        guard layoutSwapped && canSwapLayout else { return s.target }
        return s.target == .us ? .norwegian : .us
    }
    private func hasUser(_ i: Int) -> Bool { session?.hasUser?(i) ?? false }
    private func userFor(_ i: Int) -> Bool { userMode && hasUser(i) }
    private func enterFor(_ i: Int) -> Bool { enterOverride ?? session?.enter?(i) ?? false }
    private var timer: Timer?
    private var tempKeys: [UInt32] = []
    private let panel = OverlayPanel()

    var activeKind: Kind? { session?.kind }

    func begin(_ s: Session) {
        guard session == nil else { return }
        guard s.count > 0 else { NSSound.beep(); return }
        session = s
        order = Array(0..<s.count)
        index = 0
        enterOverride = nil
        codeMode = false
        userMode = false
        layoutSwapped = false
        optionSeen = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)

        // Midlertidige taster så lenge økten varer (⌥ kan holdes nede mens man blar videre)
        let shiftCmd = shiftKey | cmdKey
        let nextKey: Int
        switch s.kind {
        case .history: nextKey = kVK_ANSI_V
        case .passwords: nextKey = kVK_ANSI_B
        case .functions: nextKey = kVK_ANSI_X
        }
        let hk = HotKeys.shared
        tempKeys = [
            hk.register(nextKey, shiftCmd | optionKey) { [weak self] in self?.advance() },
            hk.register(kVK_Escape, shiftCmd) { [weak self] in _ = self?.end() },
        ].compactMap { $0 }
        if s.remove != nil {
            tempKeys += [hk.register(kVK_Delete, shiftCmd) { [weak self] in self?.removePressed() }].compactMap { $0 }
        }
        if s.enter != nil {
            tempKeys += [
                hk.register(kVK_Return, shiftCmd) { [weak self] in self?.enterPressed() },
                hk.register(kVK_Return, shiftCmd | optionKey) { [weak self] in self?.enterPressed() },
            ].compactMap { $0 }
        }
        if s.code {
            tempKeys += [
                hk.register(kVK_ANSI_K, shiftCmd) { [weak self] in self?.codePressed() },
                hk.register(kVK_ANSI_K, shiftCmd | optionKey) { [weak self] in self?.codePressed() },
            ].compactMap { $0 }
        }
        if s.hasUser != nil {
            tempKeys += [
                hk.register(kVK_ANSI_U, shiftCmd) { [weak self] in self?.userPressed() },
                hk.register(kVK_ANSI_U, shiftCmd | optionKey) { [weak self] in self?.userPressed() },
            ].compactMap { $0 }
        }
        if s.target != .mac {
            tempKeys += [
                hk.register(kVK_ANSI_E, shiftCmd) { [weak self] in self?.layoutPressed() },
                hk.register(kVK_ANSI_E, shiftCmd | optionKey) { [weak self] in self?.layoutPressed() },
            ].compactMap { $0 }
        }
        if s.save != nil {
            tempKeys += [
                hk.register(kVK_ANSI_P, shiftCmd) { [weak self] in self?.savePressed() },
                hk.register(kVK_ANSI_P, shiftCmd | optionKey) { [weak self] in self?.savePressed() },
            ].compactMap { $0 }
        }
        if s.saveFunction != nil {
            tempKeys += [
                hk.register(kVK_ANSI_F, shiftCmd) { [weak self] in self?.saveFunctionPressed() },
                hk.register(kVK_ANSI_F, shiftCmd | optionKey) { [weak self] in self?.saveFunctionPressed() },
            ].compactMap { $0 }
        }

        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in self?.checkModifiers() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        show()
    }

    func advance() {
        guard session != nil else { return }
        index = (index + 1) % order.count
        show()
    }

    private func show() {
        guard let s = session else { return }
        let pasteNow = s.typeByDefault == optionSeen
        var action = pasteNow ? "lim inn" : "skriv som tastetrykk"
        var parts: [String] = []
        let i = order[index]
        if userFor(i) { action += ": brukernavn ⇥ passord" }
        if s.enter != nil, enterFor(order[index]) {
            action += " + Enter"
        }
        let codeActive = s.code && codeMode && !pasteNow
        if codeActive { action += " (kodemodus)" }
        let swapActive = layoutSwapped && canSwapLayout && !pasteNow
        if swapActive { action += effectiveTarget == .us ? " (engelsk)" : " (norsk)" }
        parts.append("Slipp: " + action)
        if !optionSeen { parts.append(pasteNow ? "⌥: skriv" : "⌥: lim inn") }
        if s.enter != nil { parts.append(enterFor(order[index]) ? "↩: uten Enter" : "↩: med Enter") }
        if hasUser(i) { parts.append(userMode ? "U: bare passord" : "U: med brukernavn") }
        if s.code && !pasteNow { parts.append(codeMode ? "K: uten kodemodus" : "K: kodemodus") }
        if canSwapLayout && !pasteNow { parts.append(effectiveTarget == .us ? "E: norsk" : "E: engelsk") }
        if s.save != nil { parts.append("P: lagre som passord") }
        if s.saveFunction != nil { parts.append("F: lagre som funksjon") }
        if s.remove != nil { parts.append("⌫: fjern") }
        parts.append("Esc: avbryt")
        panel.show(header: "\(s.title)  \(index + 1)/\(order.count)",
                   badge: badge(enter: s.enter != nil && enterFor(i), user: userFor(i), code: codeActive,
                                layout: swapActive ? (effectiveTarget == .us ? "EN" : "NO") : nil),
                   body: s.label(i), detail: s.detail?(i), highlight: s.kind != .history, tint: tint(s.kind),
                   hint: parts.joined(separator: "  ·  "))
    }

    /// Fargen viser hvilken liste fingrene blar i: gul = historikk, rød = passord, blå = funksjoner
    private func tint(_ kind: Kind) -> NSColor {
        switch kind {
        case .history: return .systemYellow
        case .passwords: return .systemRed
        case .functions: return .systemBlue
        }
    }

    private func badge(enter: Bool, user: Bool, code: Bool, layout: String?) -> String? {
        var b: [String] = []
        if let l = layout { b.append("⌨︎ " + l) }
        if user { b.append("👤 ⇥") }
        if enter { b.append("↩ Enter") }
        if code { b.append("{ } Kode") }
        return b.isEmpty ? nil : b.joined(separator: "  ")
    }

    private func checkModifiers() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        if flags.contains(.maskAlternate) && !optionSeen {
            optionSeen = true
            show()
        }
        guard !(flags.contains(.maskShift) && flags.contains(.maskCommand)) else { return }
        let c = Choice(typeIt: typeIt, enter: enterFor(order[index]), code: codeMode && typeIt,
                       user: userFor(order[index]), target: effectiveTarget)
        if let (s, i) = end() { s.commit(i, c) }
    }

    private func removePressed() {
        guard let s = session else { return }
        s.remove?(order.remove(at: index))
        if order.isEmpty { _ = end(); return }
        index = min(index, order.count - 1)
        show()
    }

    private func enterPressed() {
        guard session != nil else { return }
        enterOverride = !enterFor(order[index])
        show()
    }

    private func userPressed() {
        guard session != nil else { return }
        guard hasUser(order[index]) else { NSSound.beep(); return }
        userMode.toggle()
        show()
    }

    private func layoutPressed() {
        guard session != nil else { return }
        layoutSwapped.toggle()
        show()
    }

    private func codePressed() {
        guard session != nil else { return }
        codeMode.toggle()
        show()
    }

    private func savePressed() {
        if let (s, i) = end() { s.save?(i) }
    }

    private func saveFunctionPressed() {
        if let (s, i) = end() { s.saveFunction?(i) }
    }

    private func end() -> (Session, Int)? {
        guard let s = session else { return nil }
        timer?.invalidate()
        timer = nil
        tempKeys.forEach { HotKeys.shared.unregister($0) }
        tempKeys = []
        panel.orderOut(nil)
        session = nil
        return (s, order[index])
    }
}

// MARK: - Flytende overlay som aldri tar fokus

final class OverlayPanel: NSPanel {
    private let width: CGFloat = 460
    private let headerLabel = NSTextField(labelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")
    private let effect = NSVisualEffectView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        sharingType = .none   // vises ikke i skjermopptak/-deling
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 2
        contentView = effect
        // Alltid mørkt: med lyst utseende blir HUD-materialet lysegrått over hvit bakgrunn,
        // og den gule/fargede teksten blir vanskelig å lese.
        appearance = NSAppearance(named: .darkAqua)
        let dim = NSView(frame: effect.bounds)
        dim.autoresizingMask = [.width, .height]
        dim.wantsLayer = true
        dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        effect.addSubview(dim)

        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        bodyLabel.font = .systemFont(ofSize: 14)
        bodyLabel.maximumNumberOfLines = 6
        bodyLabel.lineBreakMode = .byTruncatingTail
        bodyLabel.cell?.truncatesLastVisibleLine = true
        bodyLabel.preferredMaxLayoutWidth = width - 32
        detailLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 4
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.cell?.truncatesLastVisibleLine = true
        detailLabel.preferredMaxLayoutWidth = width - 32
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.preferredMaxLayoutWidth = width - 32

        let stack = NSStackView(views: [headerLabel, bodyLabel, detailLabel, hintLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            effect.widthAnchor.constraint(equalToConstant: width),
        ])
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// badge: vises i aksentfarge etter overskriften (f.eks. «↩ Enter»)
    /// highlight: kort tekst (passordalias, funksjonsnavn) vises stort
    /// detail: liten tekst under (kommandoen bak en funksjon)
    /// tint: farge på teksten og rammen
    func show(header: String, badge: String? = nil, body: String, detail: String? = nil, highlight: Bool = false,
              tint: NSColor = .systemYellow, hint: String) {
        let h = NSMutableAttributedString(string: header, attributes: [.foregroundColor: NSColor.secondaryLabelColor])
        if let badge = badge {
            h.append(NSAttributedString(string: "   " + badge, attributes: [.foregroundColor: NSColor.controlAccentColor]))
        }
        h.addAttribute(.font, value: headerLabel.font!, range: NSRange(location: 0, length: h.length))
        headerLabel.attributedStringValue = h
        bodyLabel.font = highlight ? .systemFont(ofSize: 18, weight: .semibold) : .systemFont(ofSize: 14)
        bodyLabel.textColor = tint
        effect.layer?.borderColor = tint.withAlphaComponent(0.8).cgColor
        bodyLabel.stringValue = body.count > 600 ? String(body.prefix(600)) + "…" : body
        detailLabel.isHidden = detail == nil
        detailLabel.stringValue = detail.map { $0.count > 300 ? String($0.prefix(300)) + "…" : $0 } ?? ""
        hintLabel.stringValue = hint
        effect.layoutSubtreeIfNeeded()
        setContentSize(effect.fittingSize)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: f.midX - frame.width / 2, y: f.midY + f.height * 0.1))
        }
        orderFrontRegardless()
    }
}
