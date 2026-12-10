import Cocoa

// MARK: - Dialog for navn og kommando

enum FunctionPrompt {
    static func run(title: String, info: String, name: String = "", command: String = "",
                    pressEnter: Bool = true) -> (name: String, command: String, pressEnter: Bool)? {
        let nameField = NSTextField(string: name)
        nameField.placeholderString = "F.eks. Uptime"

        // Kommandoen kan gå over flere linjer. Ingen «smarte» erstatninger – typografiske
        // anførselstegn og tankestreker ødelegger kommandoer.
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.allowsUndo = true
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.smartInsertDeleteEnabled = false
        text.string = command
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: 340),
            scroll.heightAnchor.constraint(equalToConstant: 110),
        ])
        nameField.nextKeyView = text

        let enterBox = NSButton(checkboxWithTitle: "Trykk Enter etterpå (kjør kommandoen)", target: nil, action: nil)
        enterBox.state = pressEnter ? .on : .off

        let grid = NSGridView(views: [[NSTextField(labelWithString: "Navn:"), nameField],
                                      [NSTextField(labelWithString: "Kommando:"), scroll],
                                      [NSGridCell.emptyContentView, enterBox]])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 1).yPlacement = .top
        grid.column(at: 1).width = 340
        grid.frame.size = grid.fittingSize

        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.accessoryView = grid
        a.addButton(withTitle: "Lagre")
        a.addButton(withTitle: "Avbryt")
        a.window.initialFirstResponder = nameField

        while true {
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
            let newName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            // Bare linjeskift fjernes: et mellomrom til slutt er bevisst («Get-Service -Name »),
            // så markøren står klar for det som skal fylles inn
            let cmd = text.string.trimmingCharacters(in: .newlines)
            if newName.isEmpty || cmd.trimmingCharacters(in: .whitespaces).isEmpty {
                NSSound.beep()
                continue
            }
            return (newName, cmd, enterBox.state == .on)
        }
    }
}

// MARK: - Administrer funksjonslista

final class FunctionWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let store: FunctionStore
    private let table = NSTableView()
    private var editButton: NSButton!
    private var deleteButton: NSButton!
    private var upButton: NSButton!
    private var downButton: NSButton!

    init(store: FunctionStore) {
        self.store = store
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Funksjoner"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 420, height: 240)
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
        let nameCol = NSTableColumn(identifier: Self.nameColumn)
        nameCol.title = "Navn"
        nameCol.width = 130
        nameCol.resizingMask = .userResizingMask
        table.addTableColumn(nameCol)
        let cmdCol = NSTableColumn(identifier: Self.commandColumn)
        cmdCol.title = "Kommando"
        cmdCol.resizingMask = .autoresizingMask
        table.addTableColumn(cmdCol)
        let enterCol = NSTableColumn(identifier: Self.enterColumn)
        enterCol.title = "↩ Enter"
        enterCol.headerToolTip = "Trykk Enter etter at kommandoen er limt inn/skrevet. ↩ under ⇧⌘X overstyrer."
        enterCol.width = 60
        enterCol.resizingMask = []
        table.addTableColumn(enterCol)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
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

        let info = NSTextField(labelWithString: "Bruk ⇧⌘X for å velge. F under ⇧⌘V lagrer et historikkelement som funksjon.")
        info.toolTip = "Hold ⇧⌘ og trykk ↩ for å slå Enter av/på."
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

    // MARK: Handlinger

    @objc private func addEntry() {
        guard let r = FunctionPrompt.run(title: "Ny funksjon",
                                         info: "Navnet vises i ⇧⌘X-lista. Kommandoen skrives/limes inn når du slipper.")
        else { return }
        store.add(name: r.name, command: r.command, pressEnter: r.pressEnter)
        reload(select: store.entries.count - 1)
    }

    @objc private func editEntry() {
        let row = table.selectedRow
        guard store.entries.indices.contains(row) else { return }
        let e = store.entries[row]
        guard let r = FunctionPrompt.run(title: "Endre funksjon", info: "", name: e.name, command: e.command,
                                         pressEnter: e.pressEnter) else { return }
        store.update(at: row, name: r.name, command: r.command, pressEnter: r.pressEnter)
        reload(select: row)
    }

    @objc private func removeEntry() {
        let row = table.selectedRow
        guard store.entries.indices.contains(row) else { return }
        let a = NSAlert()
        a.messageText = "Slette «\(store.entries[row].name)»?"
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
        store.sortByName()
        reload()
    }

    @objc private func toggleEnter(_ sender: NSButton) {
        let row = table.row(for: sender)
        guard row >= 0 else { return }
        store.setPressEnter(at: row, sender.state == .on)
    }

    // MARK: Tabell

    private static let nameColumn = NSUserInterfaceItemIdentifier("name")
    private static let commandColumn = NSUserInterfaceItemIdentifier("command")
    private static let enterColumn = NSUserInterfaceItemIdentifier("enter")

    func numberOfRows(in tableView: NSTableView) -> Int { store.entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableColumn?.identifier == Self.enterColumn {
            let id = NSUserInterfaceItemIdentifier("enterCell")
            let box = tableView.makeView(withIdentifier: id, owner: nil) as? NSButton ?? {
                let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleEnter(_:)))
                b.identifier = id
                return b
            }()
            box.state = store.entries[row].pressEnter ? .on : .off
            return box
        }
        let isCommand = tableColumn?.identifier == Self.commandColumn
        let id = NSUserInterfaceItemIdentifier(isCommand ? "commandCell" : "nameCell")
        let field = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? {
            let f = NSTextField(labelWithString: "")
            f.identifier = id
            f.lineBreakMode = .byTruncatingTail
            if isCommand {
                f.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                f.textColor = .secondaryLabelColor
            }
            return f
        }()
        let e = store.entries[row]
        field.stringValue = isCommand ? e.command.replacingOccurrences(of: "\n", with: " ⏎ ") : e.name
        field.toolTip = isCommand ? e.command : nil
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
}
