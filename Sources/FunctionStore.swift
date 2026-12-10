import Foundation

// MARK: - Funksjoner
// Navngitte kommandoer (f.eks. «Uptime» → PowerShell-linje) som velges med ⇧⌘X.
// De er ikke hemmelige, så alt ligger i UserDefaults – ingen Nøkkelring.

struct FunctionEntry: Codable {
    let id: String
    var name: String
    var command: String
    var pressEnter = true    // kjør kommandoen med en gang

    init(id: String = UUID().uuidString, name: String, command: String, pressEnter: Bool) {
        self.id = id
        self.name = name
        self.command = command
        self.pressEnter = pressEnter
    }
}

final class FunctionStore {
    private let defaultsKey = "functionEntries"
    private let defaults = UserDefaults.standard

    private(set) var entries: [FunctionEntry] = []

    init() {
        if let data = defaults.data(forKey: defaultsKey),
           let list = try? JSONDecoder().decode([FunctionEntry].self, from: data) {
            entries = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: defaultsKey) }
    }

    func add(name: String, command: String, pressEnter: Bool) {
        entries.append(FunctionEntry(name: name, command: command, pressEnter: pressEnter))
        save()
    }

    func update(at index: Int, name: String, command: String, pressEnter: Bool) {
        guard entries.indices.contains(index) else { return }
        entries[index].name = name
        entries[index].command = command
        entries[index].pressEnter = pressEnter
        save()
    }

    func remove(at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries.remove(at: index)
        save()
    }

    func setPressEnter(at index: Int, _ on: Bool) {
        guard entries.indices.contains(index) else { return }
        entries[index].pressEnter = on
        save()
    }

    func move(from: Int, to: Int) {
        guard entries.indices.contains(from), entries.indices.contains(to) else { return }
        entries.insert(entries.remove(at: from), at: to)
        save()
    }

    func sortByName() {
        entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
    }
}
