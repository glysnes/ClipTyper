import Cocoa
import Carbon

// MARK: - Tastetrykk

struct Stroke {
    let keyCode: CGKeyCode
    var shift = false
    var option = false   // venstre Option (brukes for Mac-oppsett)
    var altGr = false    // AltGr på Windows (høyre Option, eller Ctrl+Alt)
    var dead = false     // død tast – må følges av mellomrom
    var command = false  // ⌘ (bare for navigering på Mac, f.eks. ⇧⌘←)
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
