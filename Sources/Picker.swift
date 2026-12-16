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
// Funksjonslista (⇧⌘X) virker som passordlista: bare navnet vises, og ↩ overstyrer Enter.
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
        let enter: ((Int) -> Bool)?             // Enter etterpå som standard for elementet (nil = ikke aktuelt)
        let code: Bool                          // K: kodemodus er aktuelt
        let hasUser: ((Int) -> Bool)?           // U: elementet har brukernavn (nil = ikke aktuelt)
        let commit: (Int, Choice) -> Void
        let save: ((Int) -> Void)?              // P: lagre i passordlista
        let saveFunction: ((Int) -> Void)?      // F: lagre som funksjon
        let remove: ((Int) -> Void)?            // ⌫: fjern fra lista
        var concealed: ((Int) -> Bool)? = nil   // skjult element (vises ikke, heller ikke lengden)
    }

    private var session: Session?
    private var order: [Int] = []   // gjenværende indekser i økten (⌫ fjerner herfra)
    private var index = 0
    private var optionFlipped = false  // hvert nytt trykk på ⌥ bytter mellom å skrive og lime inn
    private var optionDown = false     // ⌥ holdes nede nå (for å se nye trykk)
    private var typeIt: Bool { (session?.typeByDefault ?? false) != optionFlipped }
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
        optionDown = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
        optionFlipped = optionDown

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
        show(roll: true)
    }

    /// roll: hjulet ruller ett hakk opp (neste element glir inn i fokus)
    private func show(roll: Bool = false) {
        guard let s = session else { return }
        let pasteNow = s.typeByDefault == optionFlipped
        let i = order[index]
        let codeActive = s.code && codeMode && !pasteNow
        let swapActive = layoutSwapped && canSwapLayout && !pasteNow
        let concealed = s.concealed?(i) ?? false

        // Faste plasser hele økten: et valg som er av vises dempet i stedet for å forsvinne,
        // så merkelappene ikke flytter seg når man bytter mellom å skrive og lime inn
        var flags: [OverlayFlag] = []
        if s.hasUser != nil { flags.append(OverlayFlag("person.fill", "Brukernavn", on: userFor(i))) }
        if s.enter != nil { flags.append(OverlayFlag("return", "Enter", on: enterFor(i))) }
        if s.code { flags.append(OverlayFlag("curlybraces", "Kode", on: codeActive)) }
        if canSwapLayout {
            flags.append(OverlayFlag("globe", effectiveTarget == .us ? "EN" : "NO", variants: ["EN", "NO"], on: swapActive))
        }

        // Samme taster hele økten (det som ikke gjelder nå vises dempet), og hver forklaring er like bred
        // som sin lengste variant, så tastene står på samme plass uansett hva de viser
        var hints: [OverlayHint] = [OverlayHint(nextKeyLabel(s.kind), "neste")]
        hints.append(OverlayHint("⌥", pasteNow ? "skriv i stedet" : "lim inn i stedet",
                                 variants: ["skriv i stedet", "lim inn i stedet"]))
        if s.enter != nil {
            hints.append(OverlayHint("↩", enterFor(i) ? "uten Enter" : "med Enter", variants: ["uten Enter", "med Enter"]))
        }
        if s.hasUser != nil {
            hints.append(OverlayHint("U", userMode ? "bare passord" : "med brukernavn",
                                     variants: ["bare passord", "med brukernavn"], enabled: hasUser(i)))
        }
        if s.code {
            hints.append(OverlayHint("K", codeMode ? "uten kodemodus" : "kodemodus",
                                     variants: ["uten kodemodus", "kodemodus"], enabled: !pasteNow))
        }
        if canSwapLayout {
            hints.append(OverlayHint("E", effectiveTarget == .us ? "norsk" : "engelsk",
                                     variants: ["norsk", "engelsk"], enabled: !pasteNow))
        }
        if s.save != nil { hints.append(OverlayHint("P", "lagre som passord")) }
        if s.saveFunction != nil { hints.append(OverlayHint("F", "lagre som funksjon", enabled: !concealed)) }
        if s.remove != nil { hints.append(OverlayHint("⌫", "fjern")) }
        hints.append(OverlayHint("Esc", "avbryt"))

        // Rullehjulet: opptil to naboer over og under. Over vises bare elementer som faktisk ligger før
        // (ingen omløp), så det er tomt over det første – da ser man at man står på det første. Under går
        // lista rundt, så man ser hva som kommer etter det siste. Hvert element vises bare én gang.
        let rest = order.count - 1
        let aboveCount = min(2, index, rest / 2)
        let belowCount = min(2, rest - aboveCount)
        // id = elementets indeks i lista, som er stabil i hele økten (også når ⌫ fjerner noe)
        let wheel = (-aboveCount...belowCount).map { k -> WheelItem in
            let j = order[((index + k) % order.count + order.count) % order.count]
            return WheelItem(id: j, offset: k, text: (s.concealed?(j) ?? false) ? "•••••• (skjult)" : s.label(j))
        }

        panel.show(OverlayContent(
            title: s.title, symbol: symbol(s.kind), tint: tint(s.kind),
            position: index, total: order.count,
            body: s.label(i), highlight: s.kind != .history, concealed: concealed,
            action: pasteNow ? "Lim inn" : "Skriv som tastetrykk",
            actionSymbol: pasteNow ? "doc.on.clipboard" : "keyboard",
            flags: flags, wheel: wheel, hints: hints), animated: roll)
    }

    private func nextKeyLabel(_ kind: Kind) -> String {
        switch kind {
        case .history: return "V"
        case .passwords: return "B"
        case .functions: return "X"
        }
    }

    private func symbol(_ kind: Kind) -> String {
        switch kind {
        case .history: return "list.clipboard"
        case .passwords: return "key.fill"
        case .functions: return "terminal.fill"
        }
    }

    /// Fargen viser hvilken liste fingrene blar i: gul = historikk, rød = passord, blå = funksjoner
    private func tint(_ kind: Kind) -> NSColor {
        switch kind {
        case .history: return .systemYellow
        case .passwords: return .systemRed
        case .functions: return .systemBlue
        }
    }

    private func checkModifiers() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let alt = flags.contains(.maskAlternate)
        if alt != optionDown {
            optionDown = alt
            if alt { optionFlipped.toggle(); show() }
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
        show(roll: true)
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

struct OverlayContent {
    var title: String
    var symbol: String                              // SF Symbol for lista
    var tint: NSColor                               // farge for lista: ramme, stripe, ikon, merkelapper
    var position: Int                               // 0-basert
    var total: Int
    var body: String
    var highlight: Bool                             // kort tekst (alias, funksjonsnavn) vises stort
    var concealed: Bool                             // skjult innhold – vises ikke
    var action: String                              // hva som skjer når ⇧⌘ slippes
    var actionSymbol: String
    var flags: [OverlayFlag]                        // valg (Enter, kodemodus …), på eller av
    var wheel: [WheelItem]                          // elementene i hjulet, med plass (0 = valgt)
    var hints: [OverlayHint]                        // tastetopp + forklaring
}

/// Merkelapp for et valg. variants: alle tekster den kan vise, så bredden er fast.
struct OverlayFlag {
    let symbol: String
    let text: String
    let variants: [String]
    let on: Bool
    init(_ symbol: String, _ text: String, variants: [String] = [], on: Bool) {
        self.symbol = symbol; self.text = text; self.variants = variants; self.on = on
    }
}

/// Tastetopp + forklaring. variants: alle forklaringer den kan vise, så bredden er fast.
struct OverlayHint {
    let key: String
    let label: String
    let variants: [String]
    let enabled: Bool
    init(_ key: String, _ label: String, variants: [String] = [], enabled: Bool = true) {
        self.key = key; self.label = label; self.variants = variants; self.enabled = enabled
    }
}

struct WheelItem {
    let id: Int        // stabil gjennom økten
    let offset: Int    // plass i hjulet: negativ over, 0 = valgt, positiv under
    let text: String   // én linje, vises når elementet ikke er valgt
}

/// y-aksen peker nedover, så rammene i hjulet kan regnes ovenfra
private class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class OverlayPanel: NSPanel {
    private let width: CGFloat = 560
    private let pad: CGFloat = 20
    private var inner: CGFloat { width - 2 * pad }
    private let effect = NSVisualEffectView()
    private let stack = NSStackView()
    private var topEdge: CGFloat?        // overkanten holdes fast mens man blar
    private var height: CGFloat = 0      // høyden krymper aldri i løpet av en økt, så overlayet ikke hopper
    private var wheel: WheelView?        // beholdes gjennom økten, så radene kan rulle

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 100),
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
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1.5
        contentView = effect
        // Alltid mørkt: med lyst utseende blir HUD-materialet lysegrått over hvit bakgrunn,
        // og teksten blir vanskelig å lese.
        appearance = NSAppearance(named: .darkAqua)
        let dim = NSView(frame: effect.bounds)
        dim.autoresizingMask = [.width, .height]
        dim.wantsLayer = true
        dim.layer?.backgroundColor = NSColor(white: 0.06, alpha: 0.72).cgColor
        effect.addSubview(dim)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 16, left: pad, bottom: 18, right: pad)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: effect.bottomAnchor),
            effect.widthAnchor.constraint(equalToConstant: width),
        ])
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        topEdge = nil
        height = 0
        wheel = nil
    }

    /// animated: radene i hjulet glir til nye plasser (neste, ⌫); ellers oppdateres de på stedet
    func show(_ c: OverlayContent, animated: Bool = false) {
        let hints = flow(c.hints.map { hint($0) }, hSpacing: 14, vSpacing: 7)
        let w: WheelView
        if let existing = wheel {
            // Hjulet blir stående; bare topptekst, handlingslinje og taster byttes
            w = existing
            replace(at: 0, with: header(c))
            replace(at: 3, with: actionRow(c))
            replace(at: 4, with: hints)
        } else {
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            effect.layer?.borderColor = c.tint.withAlphaComponent(0.85).cgColor
            w = WheelView(width: inner, maxHeight: cardHeight(c), tint: c.tint)
            wheel = w
            add(header(c))
            add(w)
            add(divider())
            add(actionRow(c))
            add(hints)
        }
        w.update(c.wheel, animated: animated && isVisible, duration: 0.7) { [unowned self] in self.card(c) }

        effect.layoutSubtreeIfNeeded()
        height = max(height, stack.fittingSize.height)
        let size = NSSize(width: width, height: height)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            let top = topEdge ?? (f.midY + f.height * 0.3)
            topEdge = top
            let y = max(f.minY + 12, top - size.height)
            let r = NSRect(x: f.midX - size.width / 2, y: y, width: size.width, height: size.height)
            if r != frame { setFrame(r, display: true) }
        } else {
            setContentSize(size)
        }

        if isVisible {
            orderFrontRegardless()
        } else {
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                animator().alphaValue = 1
            }
        }
    }

    // MARK: Seksjoner

    private func add(_ v: NSView) {
        stack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalToConstant: inner).isActive = true
    }

    private func replace(at i: Int, with v: NSView) {
        stack.arrangedSubviews[i].removeFromSuperview()
        stack.insertArrangedSubview(v, at: i)
        v.widthAnchor.constraint(equalToConstant: inner).isActive = true
    }

    /// Ikon + tittel til venstre; prikker og «3 / 12» låst til høyre kant
    private func header(_ c: OverlayContent) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let iconBox = NSView()
        iconBox.wantsLayer = true
        iconBox.layer?.backgroundColor = c.tint.withAlphaComponent(0.2).cgColor
        iconBox.layer?.cornerRadius = 7
        let icon = NSImageView(image: symbol(c.symbol, 13) ?? NSImage())
        icon.contentTintColor = c.tint
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(icon)

        let title = NSTextField(labelWithAttributedString: NSAttributedString(
            string: c.title.uppercased(),
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold), .kern: 1.4,
                         .foregroundColor: NSColor.white]))

        let counter = text("\(c.position + 1) / \(c.total)",
                           .monospacedDigitSystemFont(ofSize: 12, weight: .semibold), NSColor(white: 1, alpha: 0.55))
        counter.alignment = .right

        let dotRow = dots(c)
        for v in [iconBox, title, counter, dotRow] {
            v.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(v)
        }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 26),
            iconBox.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            iconBox.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 26),
            iconBox.heightAnchor.constraint(equalToConstant: 26),
            icon.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 10),
            title.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            counter.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            counter.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            counter.widthAnchor.constraint(equalToConstant: 52),
            dotRow.trailingAnchor.constraint(equalTo: counter.leadingAnchor, constant: -8),
            dotRow.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func dots(_ c: OverlayContent) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 4
        guard c.total > 1 && c.total <= 20 else { return row }
        for i in 0..<c.total {
            let d = NSView()
            d.wantsLayer = true
            let current = i == c.position
            d.layer?.backgroundColor = (current ? c.tint : NSColor(white: 1, alpha: 0.2)).cgColor
            d.layer?.cornerRadius = 3
            d.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                d.widthAnchor.constraint(equalToConstant: current ? 14 : 6),
                d.heightAnchor.constraint(equalToConstant: 6),
            ])
            row.addArrangedSubview(d)
        }
        return row
    }

    /// Feltet har fast høyde per liste; lang tekst kuttes med «…» i stedet for at feltet vokser
    private func cardHeight(_ c: OverlayContent) -> CGFloat {
        c.highlight ? 60 : 72   // passord og funksjoner (bare navnet) / historikk
    }

    /// Innholdet til det valgte elementet. Bakgrunnen og stripen er feltet i hjulet, som står stille.
    private func card(_ c: OverlayContent) -> NSView {
        let card = NSView()

        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        let textWidth = inner - 4 - 16 - 14

        if c.concealed {
            let lock = NSImageView(image: symbol("lock.fill", 13) ?? NSImage())
            lock.contentTintColor = c.tint
            let l = text("Skjult innhold", .systemFont(ofSize: 15, weight: .medium), NSColor(white: 1, alpha: 0.75))
            let row = NSStackView(views: [lock, l])
            row.orientation = .horizontal
            row.spacing = 8
            content.addArrangedSubview(row)
        } else if c.highlight {
            content.addArrangedSubview(wrapping(c.body, .systemFont(ofSize: 22, weight: .semibold), .white,
                                                lines: 1, width: textWidth))
        } else {
            let trimmed = c.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                content.addArrangedSubview(text("(bare mellomrom)", .systemFont(ofSize: 14).withTraits(.italic),
                                                NSColor(white: 1, alpha: 0.5)))
            } else {
                // Flere linjer eller tabulator ser ut som kode: monospace bevarer innrykket
                let code = c.body.contains("\n") || c.body.contains("\t")
                let font: NSFont = code ? .monospacedSystemFont(ofSize: 12, weight: .regular)
                                        : .systemFont(ofSize: 15, weight: .regular)
                let shown = c.body.count > 800 ? String(c.body.prefix(800)) + "…" : c.body
                content.addArrangedSubview(wrapping(code ? shown : trimmed, font, NSColor(white: 1, alpha: 0.94),
                                                    lines: code ? 3 : 2, width: textWidth))
            }
        }

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -14),
            content.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: card.topAnchor, constant: 10),
        ])
        return card
    }

    private func divider() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.09).cgColor
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }

    /// «Slipp ⇧⌘  →  Lim inn» til venstre, aktive valg som merkelapper til høyre på samme linje
    private func actionRow(_ c: OverlayContent) -> NSView {
        let row = NSView()
        let icon = NSImageView(image: symbol(c.actionSymbol, 14) ?? NSImage())
        icon.contentTintColor = c.tint
        let s = NSMutableAttributedString(string: "Slipp ⇧⌘   ", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.55)])
        s.append(NSAttributedString(string: "→   ", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.35)]))
        s.append(NSAttributedString(string: c.action, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]))
        let label = NSTextField(labelWithAttributedString: s)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let left = NSStackView(views: [icon, label])
        left.orientation = .horizontal
        left.spacing = 9

        let chips = NSStackView(views: c.flags.map { chip($0, tint: c.tint) })
        chips.orientation = .horizontal
        chips.spacing = 6

        for v in [left, chips] {
            v.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(v)
        }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 24),
            left.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            left.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            chips.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            chips.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: chips.leadingAnchor, constant: -10),
        ])
        return row
    }

    // MARK: Byggeklosser

    /// Merkelapp for et valg: i listas farge når det er på, som en svak kontur når det er av
    private func chip(_ f: OverlayFlag, tint: NSColor) -> NSView {
        let fg = f.on ? (tint.blended(withFraction: 0.35, of: .white) ?? tint) : NSColor(white: 1, alpha: 0.3)
        let icon = NSImageView(image: symbol(f.symbol, 10, .bold) ?? NSImage())
        icon.contentTintColor = fg
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let t = text(f.text, font, fg)
        fixWidth(t, font: font, variants: [f.text] + f.variants)
        let b = box(icon, t, insets: NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 9),
                    bg: f.on ? tint.withAlphaComponent(0.2) : .clear, radius: 10,
                    border: f.on ? tint.withAlphaComponent(0.55) : NSColor(white: 1, alpha: 0.12))
        b.spacing = 5
        return b
    }

    /// Gir teksten bredden til den lengste varianten, så nabovisningene ikke flytter seg når den endres
    private func fixWidth(_ t: NSTextField, font: NSFont, variants: [String]) {
        let w = variants.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
        t.translatesAutoresizingMaskIntoConstraints = false
        t.widthAnchor.constraint(equalToConstant: w + 4).isActive = true
    }

    /// Tastetopp + forklaring; dempet når tasten ikke gjelder akkurat nå
    private func hint(_ h: OverlayHint) -> NSView {
        let k = text(h.key, .systemFont(ofSize: 11, weight: .semibold), .white)
        k.alignment = .center
        let cap = box(k, insets: NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 6),
                      bg: NSColor(white: 1, alpha: 0.13), radius: 5, border: NSColor(white: 1, alpha: 0.2))
        cap.widthAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
        let font = NSFont.systemFont(ofSize: 11.5)
        let l = text(h.label, font, NSColor(white: 1, alpha: 0.62))
        if !h.variants.isEmpty { fixWidth(l, font: font, variants: [h.label] + h.variants) }
        let row = NSStackView(views: [cap, l])
        row.orientation = .horizontal
        row.spacing = 6
        row.alphaValue = h.enabled ? 1 : 0.35
        return row
    }

    /// Legger visningene etter hverandre og bryter til ny rad når bredden er brukt opp
    private func flow(_ views: [NSView], hSpacing: CGFloat, vSpacing: CGFloat) -> NSStackView {
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = vSpacing
        var row: NSStackView?
        var used: CGFloat = 0
        for v in views {
            let w = v.fittingSize.width
            if row == nil || used + hSpacing + w > inner {
                let r = NSStackView()
                r.orientation = .horizontal
                r.spacing = hSpacing
                col.addArrangedSubview(r)
                row = r
                used = w
            } else {
                used += hSpacing + w
            }
            row?.addArrangedSubview(v)
        }
        return col
    }

    private func box(_ views: NSView..., insets: NSEdgeInsets, bg: NSColor, radius: CGFloat,
                     border: NSColor? = nil) -> NSStackView {
        let b = NSStackView(views: views)
        b.orientation = .horizontal
        b.edgeInsets = insets
        b.wantsLayer = true
        b.layer?.backgroundColor = bg.cgColor
        b.layer?.cornerRadius = radius
        if let border = border {
            b.layer?.borderWidth = 1
            b.layer?.borderColor = border.cgColor
        }
        return b
    }

    private func text(_ s: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = font
        l.textColor = color
        return l
    }

    private func wrapping(_ s: String, _ font: NSFont, _ color: NSColor, lines: Int, width: CGFloat) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = font
        l.textColor = color
        limit(l, lines: lines, width: width)
        return l
    }

    private func limit(_ l: NSTextField, lines: Int, width: CGFloat) {
        l.maximumNumberOfLines = lines
        l.lineBreakMode = .byTruncatingTail
        l.cell?.truncatesLastVisibleLine = true
        l.preferredMaxLayoutWidth = width
    }

    private func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
}

private extension NSFont {
    func withTraits(_ traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        NSFont(descriptor: fontDescriptor.withSymbolicTraits(traits), size: pointSize) ?? self
    }
}

// MARK: - Rullehjulet

/// Som hjulet når man stiller alarm på iPhone: et felt i midten (med fargestripen) og rader som ruller
/// gjennom det. Hver rad beholdes mens man blar, glir fra plass til plass og toner mellom én linje
/// (utenfor feltet) og full visning (i feltet). Feltet har fast høyde, så overlayet står stille.
private final class WheelView: FlippedView {
    private final class Row: FlippedView {
        let line = NSTextField(labelWithString: "")
        var full: NSView?
        var offset = 0
    }

    private let farH: CGFloat = 18, nearH: CGFloat = 22, farGap: CGFloat = 4, nearGap: CGFloat = 8
    private let w: CGFloat
    private let maxH: CGFloat      // feltets høyde; radene er like høye, med innholdet sentrert
    private let total: CGFloat
    private let bandH: CGFloat
    private let band = NSView()
    private let bar = NSView()
    private var rows: [Int: Row] = [:]
    private var leaving: [Row] = []

    init(width: CGFloat, maxHeight: CGFloat, tint: NSColor) {
        w = width
        maxH = maxHeight
        bandH = maxHeight
        total = 2 * (farH + farGap + nearH + nearGap) + maxHeight
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: total))
        wantsLayer = true
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: total).isActive = true

        band.wantsLayer = true
        band.layer?.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
        band.layer?.cornerRadius = 10
        band.layer?.masksToBounds = true
        band.layer?.borderWidth = 1
        band.layer?.borderColor = NSColor(white: 1, alpha: 0.06).cgColor
        bar.wantsLayer = true
        bar.layer?.backgroundColor = tint.cgColor
        bar.autoresizingMask = [.height]
        band.addSubview(bar)
        addSubview(band)
        layoutBand(animated: false)

        // Toner ut øverst og nederst, så rader som ruller inn og ut kommer og går mykt
        let mask = CAGradientLayer()
        mask.frame = bounds
        mask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        let fade = Double(farH / total)
        mask.locations = [0, NSNumber(value: fade), NSNumber(value: 1 - fade), 1]
        layer?.mask = mask
    }

    required init?(coder: NSCoder) { fatalError() }

    private func layoutBand(animated: Bool) {
        let f = NSRect(x: 0, y: total / 2 - bandH / 2, width: w, height: bandH)
        if animated {
            band.animator().frame = f
            bar.animator().frame = NSRect(x: 0, y: 0, width: 4, height: bandH)
        } else {
            band.frame = f
            bar.frame = NSRect(x: 0, y: 0, width: 4, height: bandH)
        }
    }

    /// Midten av plass k (0 = feltet, negativ over, positiv under), regnet ut fra feltets høyde nå
    private func center(_ k: Int) -> CGFloat {
        var d: CGFloat = 0
        if abs(k) >= 1 { d = bandH / 2 + nearGap + nearH / 2 }
        if abs(k) >= 2 { d += nearH / 2 + farGap + farH / 2 }
        if abs(k) >= 3 { d += CGFloat(abs(k) - 2) * (farH + farGap) }
        return total / 2 + (k < 0 ? -d : d)
    }

    private func lineAlpha(_ k: Int) -> CGFloat { [0, 0.6, 0.28, 0.14, 0][min(abs(k), 4)] }

    private func frame(for k: Int) -> NSRect {
        NSRect(x: 0, y: center(k) - maxH / 2, width: w, height: maxH)
    }

    private func makeRow(_ item: WheelItem) -> Row {
        let r = Row(frame: frame(for: item.offset))
        r.wantsLayer = true
        let oneLine = item.text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ⏎ ")
        r.line.stringValue = oneLine.isEmpty ? "(bare mellomrom)" : oneLine
        r.line.font = .systemFont(ofSize: 13.5, weight: .medium)
        r.line.textColor = .white
        r.line.lineBreakMode = .byTruncatingTail
        r.line.wantsLayer = true
        let h = r.line.fittingSize.height
        r.line.frame = NSRect(x: 20, y: (maxH - h) / 2, width: w - 34, height: h)   // på linje med teksten i feltet
        r.addSubview(r.line)
        addSubview(r)
        return r
    }

    /// Setter raden på plass k – direkte, eller via animator() inne i en animasjonsgruppe
    private func place(_ r: Row, at k: Int, animated: Bool, fadeOut: Bool = false) {
        let frame = frame(for: k)
        let line = fadeOut ? 0 : lineAlpha(k)
        let full: CGFloat = (k == 0 && !fadeOut) ? 1 : 0
        if animated {
            r.animator().frame = frame
            r.line.animator().alphaValue = line
            r.full?.animator().alphaValue = full
        } else {
            r.frame = frame
            r.line.alphaValue = line
            r.full?.alphaValue = full
        }
    }

    /// Fryser en visning der den er nå (midt i en animasjon), så neste animasjon fortsetter derfra
    private func freeze(_ v: NSView) {
        if let p = v.layer?.presentation() {
            v.frame = p.frame
            v.alphaValue = CGFloat(p.opacity)
        }
        v.layer?.removeAllAnimations()
    }

    func update(_ items: [WheelItem], animated: Bool, duration: TimeInterval, makeFull: () -> NSView) {
        if animated {
            for r in Array(rows.values) + leaving {
                freeze(r)
                freeze(r.line)
                r.full.map(freeze)
            }
            freeze(band)
            freeze(bar)
        }

        var next: [Int: Row] = [:]
        var moves: [(Row, Int)] = []
        var newRows: [(Row, Int)] = []
        for item in items {
            let r: Row
            // En rad som bare flytter ett hakk, glir dit. Hopper den lenger (lista går rundt), rulles
            // den gamle ut og en ny ruller inn nedenfra.
            if let old = rows[item.id], !animated || abs(old.offset - item.offset) <= 1 {
                r = old
                rows[item.id] = nil
            } else {
                r = makeRow(item)
                newRows.append((r, item.offset))
            }
            if item.offset == 0 {
                if r.full == nil {
                    let f = makeFull()
                    f.frame = r.bounds
                    f.autoresizingMask = [.width, .height]
                    f.wantsLayer = true
                    f.alphaValue = 0
                    r.addSubview(f)
                    r.full = f
                }
            }
            next[item.id] = r
            moves.append((r, item.offset))
        }
        let gone = Array(rows.values)
        rows = next
        leaving += gone

        // Nye rader starter ett hakk lenger ned (usynlige) og ruller inn derfra
        for (r, k) in newRows { place(r, at: animated ? k + 1 : k, animated: false, fadeOut: animated) }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.25, 1)
                ctx.allowsImplicitAnimation = true
                layoutBand(animated: true)
                for (r, k) in moves { place(r, at: k, animated: true) }
                for r in gone { place(r, at: r.offset - 1, animated: true, fadeOut: true) }
            }, completionHandler: { [weak self] in
                guard let self = self else { return }
                for r in gone {
                    r.removeFromSuperview()
                    self.leaving.removeAll { $0 === r }
                }
            })
        } else {
            layoutBand(animated: false)
            for (r, k) in moves { place(r, at: k, animated: false) }
            gone.forEach { $0.removeFromSuperview() }
            leaving.removeAll { r in gone.contains { $0 === r } }
        }
        for (r, k) in moves { r.offset = k }
    }
}
