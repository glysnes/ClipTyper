import Cocoa
import Security

/// Ser etter nye versjoner under GitHub Releases og installerer dem på stedet.
/// En nedlastet app tas bare i bruk hvis den oppfyller den kjørende appens Designated Requirement,
/// altså samme bundle-ID og samme signeringssertifikat – en endret eller falsk zip avvises.
final class Updater {
    static let repo = "glysnes/ClipTyper"
    static let assetName = "ClipTyper.zip"

    struct Release {
        let version: String
        let pageURL: URL
        let zipURL: URL
    }

    /// Satt når en nyere versjon er funnet
    private(set) var available: Release?
    private(set) var checking = false
    /// Kalles på hovedtråden når `available` eller `checking` endres
    var onChange: (() -> Void)?
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Sjekker kort etter oppstart og deretter én gang i døgnet
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
    }

    private func checkIfDue() {
        let last = defaults.double(forKey: "lastUpdateCheck")
        if Date().timeIntervalSince1970 - last > 24 * 3600 { check(completion: nil) }
    }

    /// Henter siste utgivelse. `completion` får en feilmelding, eller nil ved suksess.
    func check(completion: ((String?) -> Void)?) {
        guard !checking else { return }
        checking = true
        onChange?()
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ClipTyper", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        URLSession.shared.dataTask(with: req) { data, resp, error in
            var message: String?
            var found: Release?
            if let error = error {
                message = error.localizedDescription
            } else if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                message = http.statusCode == 404 ? "Fant ingen utgivelser på GitHub." : "GitHub svarte med status \(http.statusCode)."
            } else if let data = data, let release = Self.parse(data) {
                if Self.isNewer(release.version, than: Self.currentVersion) { found = release }
            } else {
                message = "Kunne ikke lese svaret fra GitHub."
            }
            DispatchQueue.main.async {
                self.checking = false
                if message == nil {
                    self.available = found
                    self.defaults.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
                }
                self.onChange?()
                completion?(message)
            }
        }.resume()
    }

    private static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)),
              let assets = json["assets"] as? [[String: Any]],
              let asset = assets.first(where: { $0["name"] as? String == assetName }),
              let zip = (asset["browser_download_url"] as? String).flatMap(URL.init(string:))
        else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: version, pageURL: page, zipURL: zip)
    }

    /// Sammenligner «1.2.10» med «1.2.9» tall for tall
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    enum InstallError: LocalizedError {
        case translocated, notWritable, badArchive, badSignature(String), unzipFailed
        var errorDescription: String? {
            switch self {
            case .translocated:
                return "ClipTyper kjører fra en midlertidig plassering. Flytt ClipTyper.app til Programmer-mappen, start den derfra og prøv igjen."
            case .notWritable:
                return "Har ikke skrivetilgang til mappen der ClipTyper ligger. Last ned den nye versjonen manuelt."
            case .badArchive:
                return "Den nedlastede filen inneholdt ikke ClipTyper.app."
            case .unzipFailed:
                return "Kunne ikke pakke ut den nedlastede filen."
            case .badSignature(let why):
                return "Den nedlastede appen er ikke signert av samme utvikler som denne, og blir ikke installert. (\(why))"
            }
        }
    }

    /// Laster ned, kontrollerer signaturen, bytter ut appen og starter den nye versjonen.
    /// `completion` kalles på hovedtråden med en feil hvis noe gikk galt; ved suksess avsluttes appen.
    func install(_ release: Release, completion: @escaping (Error?) -> Void) {
        let appURL = Bundle.main.bundleURL
        if appURL.path.contains("/AppTranslocation/") { completion(InstallError.translocated); return }
        let parent = appURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else { completion(InstallError.notWritable); return }

        URLSession.shared.downloadTask(with: release.zipURL) { tmp, resp, error in
            let fail: (Error) -> Void = { e in DispatchQueue.main.async { completion(e) } }
            if let error = error { fail(error); return }
            guard let tmp = tmp, (resp as? HTTPURLResponse)?.statusCode == 200 else { fail(InstallError.badArchive); return }
            do {
                let fm = FileManager.default
                let work = fm.temporaryDirectory.appendingPathComponent("ClipTyperUpdate-\(UUID().uuidString)")
                try fm.createDirectory(at: work, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: work) }
                let zip = work.appendingPathComponent(Self.assetName)
                try fm.moveItem(at: tmp, to: zip)

                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = ["-x", "-k", zip.path, work.path]
                try ditto.run()
                ditto.waitUntilExit()
                guard ditto.terminationStatus == 0 else { throw InstallError.unzipFailed }

                let newApp = work.appendingPathComponent("ClipTyper.app")
                guard fm.fileExists(atPath: newApp.path) else { throw InstallError.badArchive }
                try Self.verify(newApp)

                // Bytt ut på stedet. Samme sti og signatur gjør at Tilgjengelighet og innloggingsobjektet beholdes.
                _ = try fm.replaceItemAt(appURL, withItemAt: newApp)
                DispatchQueue.main.async { Self.relaunch(appURL) }
            } catch {
                fail(error)
            }
        }.resume()
    }

    /// Krever at den nye appen er gyldig signert og oppfyller den kjørende appens Designated Requirement
    private static func verify(_ newApp: URL) throws {
        var selfCode: SecCode?
        var selfStatic: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode = selfCode,
              SecCodeCopyStaticCode(selfCode, [], &selfStatic) == errSecSuccess, let selfStatic = selfStatic,
              SecCodeCopyDesignatedRequirement(selfStatic, [], &requirement) == errSecSuccess, let requirement = requirement
        else { throw InstallError.badSignature("fant ikke egen signatur") }

        var newCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(newApp as CFURL, [], &newCode) == errSecSuccess, let newCode = newCode
        else { throw InstallError.badSignature("ikke signert") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(newCode, flags, requirement)
        guard status == errSecSuccess else {
            let why = SecCopyErrorMessageString(status, nil) as String? ?? "kode \(status)"
            throw InstallError.badSignature(why)
        }
    }

    /// Venter til denne prosessen er avsluttet, og åpner så appen på nytt
    private static func relaunch(_ appURL: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let sh = Process()
        sh.executableURL = URL(fileURLWithPath: "/bin/sh")
        sh.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", appURL.path]
        try? sh.run()
        NSApp.terminate(nil)
    }
}
