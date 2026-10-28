import Cocoa

// MARK: - Dialog for alias + passord

enum EntryPrompt {
    /// askPassword: nil = ikke spør om passord, false = valgfritt (tomt beholder), true = påkrevd
    static func run(title: String, info: String, alias: String = "", askPassword: Bool?) -> (alias: String, password: String?)? {
        let aliasField = NSTextField(string: alias)
        aliasField.placeholderString = "Alias"
        let pwField = NSSecureTextField(string: "")
        pwField.placeholderString = askPassword == false ? "Uendret" : "Passord"

        var rows: [[NSView]] = [[NSTextField(labelWithString: "Alias:"), aliasField]]
        if askPassword != nil { rows.append([NSTextField(labelWithString: "Passord:"), pwField]) }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 240
        grid.frame.size = grid.fittingSize

        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.accessoryView = grid
        a.addButton(withTitle: "Lagre")
        a.addButton(withTitle: "Avbryt")
        a.window.initialFirstResponder = aliasField

        while true {
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
            let newAlias = aliasField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let pw = pwField.stringValue
            if newAlias.isEmpty || (askPassword == true && pw.isEmpty) {
                NSSound.beep()
                continue
            }
            return (newAlias, askPassword == nil || pw.isEmpty ? nil : pw)
        }
    }
}

// MARK: - Administrer passordlista

final class PasswordWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let store: PasswordStore
    private let table = NSTableView()
    private var editButton: NSButton!
    private var deleteButton: NSButton!
    private var upButton: NSButton!
    private var downButton: NSButton!

    init(store: PasswordStore) {
        self.store = store
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Passordliste"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 360, height: 240)
        super.init(window: w)
        buildUI()
        w.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        return b
    }

    private func buildUI() {
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("alias"))
        col.title = "Alias"
        table.addTableColumn(col)
        table.dataSource = self
        table.delegate = self
        table.doubleAction = #selector(editEntry)
        table.target = self
        table.usesAlternatingRowBackgroundColors = true

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        editButton = button("Endre…", #selector(editEntry))
        deleteButton = button("Slett", #selector(removeEntry))
        upButton = button("↑", #selector(moveUpEntry))
        downButton = button("↓", #selector(moveDownEntry))
        let buttons = NSStackView(views: [
            button("Legg til…", #selector(addEntry)), editButton, deleteButton,
            NSView(), upButton, downButton, button("Sorter A–Å", #selector(sortAlpha)),
        ])
        buttons.setHuggingPriority(.defaultLow, for: .horizontal)

        let info = NSTextField(labelWithString: "Passordene ligger i Nøkkelring og vises aldri her. Bruk ⇧⌘B for å velge.")
        info.font = .systemFont(ofSize: 11)
        info.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [scroll, buttons, info])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window!.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            buttons.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])
        updateButtons()
    }

    func present() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func reload(select row: Int? = nil) {
        table.reloadData()
        if let row = row, store.entries.indices.contains(row) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        updateButtons()
    }

    private func updateButtons() {
        let row = table.selectedRow
        editButton.isEnabled = row >= 0
        deleteButton.isEnabled = row >= 0
        upButton.isEnabled = row > 0
        downButton.isEnabled = row >= 0 && row < store.entries.count - 1
    }

    private func keychainError() {
        let a = NSAlert()
        a.messageText = "Kunne ikke lagre i Nøkkelring"
        a.informativeText = "Passordet ble ikke lagret."
        a.runModal()
    }

    // MARK: Handlinger

    @objc private func addEntry() {
        guard let r = EntryPrompt.run(title: "Nytt passord", info: "Aliaset vises i ⇧⌘B-lista. Passordet lagres i Nøkkelring.",
                                      askPassword: true), let pw = r.password else { return }
        if store.add(alias: r.alias, password: pw) { reload(select: store.entries.count - 1) } else { keychainError() }
    }

    @objc private func editEntry() {
        let row = table.selectedRow
        guard store.entries.indices.contains(row) else { return }
        guard let r = EntryPrompt.run(title: "Endre oppføring", info: "La passordfeltet stå tomt for å beholde passordet.",
                                      alias: store.entries[row].alias, askPassword: false) else { return }
        if store.update(at: row, alias: r.alias, password: r.password) { reload(select: row) } else { keychainError() }
    }

    @objc private func removeEntry() {
        let row = table.selectedRow
        guard store.entries.indices.contains(row) else { return }
        let a = NSAlert()
        a.messageText = "Slette «\(store.entries[row].alias)»?"
        a.informativeText = "Passordet slettes også fra Nøkkelring."
        a.addButton(withTitle: "Slett")
        a.addButton(withTitle: "Avbryt")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        store.remove(at: row)
        reload(select: min(row, store.entries.count - 1))
    }

    @objc private func moveUpEntry() {
        let row = table.selectedRow
        guard row > 0 else { return }
        store.move(from: row, to: row - 1)
        reload(select: row - 1)
    }

    @objc private func moveDownEntry() {
        let row = table.selectedRow
        guard row >= 0, row < store.entries.count - 1 else { return }
        store.move(from: row, to: row + 1)
        reload(select: row + 1)
    }

    @objc private func sortAlpha() {
        store.sortByAlias()
        reload()
    }

    // MARK: Tabell

    func numberOfRows(in tableView: NSTableView) -> Int { store.entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("aliasCell")
        let field = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? {
            let f = NSTextField(labelWithString: "")
            f.identifier = id
            f.lineBreakMode = .byTruncatingTail
            return f
        }()
        field.stringValue = store.entries[row].alias
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
}
