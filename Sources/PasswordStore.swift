import Foundation
import Security

// MARK: - Passordliste
// Alias og rekkefølge i UserDefaults. Alle passordene i én Keychain-oppføring ([id: passord] som JSON),
// så Nøkkelring spør høyst én gang etter hver ny bygging – ikke én gang per passord.

struct PasswordEntry: Codable {
    let id: String
    var alias: String
    var username = ""        // valgfritt; skrives før passordet med Tab imellom (U under ⇧⌘B)
    var pressEnter = false   // trykk Enter etter at passordet er limt inn/skrevet

    init(id: String, alias: String, username: String, pressEnter: Bool) {
        self.id = id
        self.alias = alias
        self.username = username
        self.pressEnter = pressEnter
    }

    // Eldre lagrede oppføringer mangler username/pressEnter
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        alias = try c.decode(String.self, forKey: .alias)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        pressEnter = try c.decodeIfPresent(Bool.self, forKey: .pressEnter) ?? false
    }
}

final class PasswordStore {
    private let service = "no.geir.cliptyper.password"
    private let account = "passwordList"
    private let defaultsKey = "passwordEntries"
    private let migratedKey = "passwordsInSingleItem"
    private let defaults = UserDefaults.standard

    private(set) var entries: [PasswordEntry] = []
    var onPasswordSaved: ((String) -> Void)?

    init() {
        if let data = defaults.data(forKey: defaultsKey),
           let list = try? JSONDecoder().decode([PasswordEntry].self, from: data) {
            entries = list
        }
        migrateLegacyItems()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: defaultsKey) }
    }

    func add(alias: String, username: String, password: String, pressEnter: Bool) -> Bool {
        let entry = PasswordEntry(id: UUID().uuidString, alias: alias, username: username, pressEnter: pressEnter)
        guard var secrets = loadSecrets() else { return false }
        secrets[entry.id] = password
        guard storeSecrets(secrets) else { return false }
        entries.append(entry)
        save()
        onPasswordSaved?(password)
        return true
    }

    /// password == nil beholder det lagrede passordet
    func update(at index: Int, alias: String, username: String, password: String?, pressEnter: Bool) -> Bool {
        if let password = password {
            guard var secrets = loadSecrets() else { return false }
            secrets[entries[index].id] = password
            guard storeSecrets(secrets) else { return false }
        }
        entries[index].alias = alias
        entries[index].username = username
        entries[index].pressEnter = pressEnter
        save()
        if let password = password { onPasswordSaved?(password) }
        return true
    }

    func remove(at index: Int) {
        let id = entries[index].id
        if var secrets = loadSecrets() {
            secrets[id] = nil
            _ = storeSecrets(secrets)
        }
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

    func sortByAlias() {
        entries.sort { $0.alias.localizedStandardCompare($1.alias) == .orderedAscending }
        save()
    }

    func password(for id: String) -> String? { loadSecrets()?[id] }

    // MARK: Keychain

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private func readData(_ account: String) -> (status: OSStatus, data: Data?) {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        return (status, result as? Data)
    }

    /// Tom liste hvis oppføringen ikke finnes ennå; nil ved feil (f.eks. avslått tilgang) –
    /// da skal ingenting skrives tilbake, ellers kunne vi overskrevet passordene med en tom liste.
    private func loadSecrets() -> [String: String]? {
        let (status, data) = readData(account)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let data = data else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }

    private func storeSecrets(_ secrets: [String: String]) -> Bool {
        guard let data = try? JSONEncoder().encode(secrets) else { return false }
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrLabel as String: "ClipTyper – passordliste"]
        let status = SecItemUpdate(query(account) as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query(account).merging(attrs) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    // MARK: Overgang fra én oppføring per passord

    private func migrateLegacyItems() {
        guard !defaults.bool(forKey: migratedKey) else { return }
        guard !entries.isEmpty else { defaults.set(true, forKey: migratedKey); return }
        guard var secrets = loadSecrets() else { return }

        var moved: [String] = []
        var complete = true
        for entry in entries where secrets[entry.id] == nil {
            let (status, data) = readData(entry.id)
            if status == errSecSuccess, let data = data, let pw = String(data: data, encoding: .utf8) {
                secrets[entry.id] = pw
                moved.append(entry.id)
            } else if status != errSecItemNotFound {
                complete = false   // avslått e.l. – prøv igjen ved neste oppstart
            }
        }
        guard storeSecrets(secrets) else { return }
        // Slett de gamle først når passordene trygt ligger i den nye oppføringen
        for id in moved { SecItemDelete(query(id) as CFDictionary) }
        if complete { defaults.set(true, forKey: migratedKey) }
    }
}
