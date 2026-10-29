import Foundation
import CryptoKit

// MARK: - Kryptert lagring av historikken
// Nøkkelen ligger i Secure Enclave og kan ikke leses ut – på disk ligger bare en referanse som bare
// virker på denne maskinens brikke. Hver lagring krypteres med ECIES: en engangsnøkkel gjør
// nøkkelutveksling med Secure Enclave-nøkkelens offentlige del, HKDF gir AES-GCM-nøkkelen.
// Filformat: engangsnøkkelens offentlige del (x9.63, 65 byte) + AES-GCM-boks (nonce + data + tag).

final class HistoryVault {
    private let dir: URL
    private var keyURL: URL { dir.appendingPathComponent("history.key") }
    private var dataURL: URL { dir.appendingPathComponent("history.bin") }
    private let info = Data("no.geir.cliptyper.history".utf8)

    static var isAvailable: Bool { SecureEnclave.isAvailable }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = support.appendingPathComponent("ClipTyper", isDirectory: true)
    }

    /// Tekstene som er lagret, nyeste først. Tom liste hvis noe mangler eller ikke kan dekrypteres.
    func load() -> [String] {
        guard let blob = try? Data(contentsOf: dataURL), blob.count > 65,
              let keyData = try? Data(contentsOf: keyURL),
              let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: keyData),
              let ephemeral = try? P256.KeyAgreement.PublicKey(x963Representation: blob.prefix(65)),
              let shared = try? key.sharedSecretFromKeyAgreement(with: ephemeral),
              let box = try? AES.GCM.SealedBox(combined: blob.dropFirst(65)),
              let plain = try? AES.GCM.open(box, using: symmetricKey(shared, ephemeral)),
              let texts = try? JSONDecoder().decode([String].self, from: plain) else { return [] }
        return texts
    }

    func save(_ texts: [String]) {
        guard !texts.isEmpty else { erase(); return }
        do {
            let key = try loadOrCreateKey()
            let ephemeral = P256.KeyAgreement.PrivateKey()
            let shared = try ephemeral.sharedSecretFromKeyAgreement(with: key.publicKey)
            let plain = try JSONEncoder().encode(texts)
            let box = try AES.GCM.seal(plain, using: symmetricKey(shared, ephemeral.publicKey))
            guard let combined = box.combined else { return }
            try write(ephemeral.publicKey.x963Representation + combined, to: dataURL)
        } catch {
            // Lagringen er en bekvemmelighet – historikken i minnet virker uansett
        }
    }

    /// Sletter historikkfilen (nøkkelen gjenbrukes)
    func erase() {
        try? FileManager.default.removeItem(at: dataURL)
    }

    private func symmetricKey(_ shared: SharedSecret, _ ephemeral: P256.KeyAgreement.PublicKey) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral.x963Representation,
                                       sharedInfo: info, outputByteCount: 32)
    }

    private func loadOrCreateKey() throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        if let data = try? Data(contentsOf: keyURL),
           let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data) {
            return key
        }
        // Mangler eller er ubrukelig (f.eks. ny Mac) – lag ny nøkkel; gammel historikk kan ikke leses uansett
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        try write(key.dataRepresentation, to: keyURL)
        return key
    }

    private func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
