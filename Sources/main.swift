// ClipTyper – taster innholdet på utklippstavlen som om du skrev det selv,
// med clipboard-historikk (⇧⌘V) og passordliste (⇧⌘B).
// Bygg med ./build.sh (krever Xcode Command Line Tools: xcode-select --install)

import Cocoa

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
