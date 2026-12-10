# ClipTyper

En menylinje-app for macOS som skriver tekst som tastetrykk. Den er laget for Remote Desktop-økter der innliming er sperret. I tillegg har den:

- clipboard-historikk (⇧⌘V)
- passordliste i Nøkkelring (⇧⌘B)
- navngitte kommandoer, «funksjoner» (⇧⌘X)

Hold ⇧⌘ nede og trykk V, B eller X flere ganger for å bla. Slipp for å lime inn eller skrive. Hjelpetekstene står nederst i menyen.

## Installere

Krever macOS 13 eller nyere, på Apple Silicon eller Intel.

1. Last ned `ClipTyper.zip` fra [siste utgivelse](https://github.com/glysnes/ClipTyper/releases/latest) og pakk den ut.
2. Flytt **ClipTyper.app** til **Programmer**-mappen. Dette er viktig: appen kan bare oppdatere seg selv når den ligger der.
3. Dobbeltklikk ClipTyper. macOS sier at appen ikke kan åpnes, fordi den ikke er notarisert av Apple. Trykk **Ferdig**.
4. Gå til **Systeminnstillinger → Personvern og sikkerhet**, bla ned og trykk **Åpne likevel** ved ClipTyper. Bekreft med passordet ditt.
5. Gi ClipTyper tilgang under **Personvern og sikkerhet → Tilgjengelighet**. Appen spør om dette selv. Tilgangen trengs for å sende tastetrykk.

Alternativ til trinn 3–4: kjør dette i Terminal etter at appen er flyttet til Programmer:

```bash
xattr -dr com.apple.quarantine /Applications/ClipTyper.app && open /Applications/ClipTyper.app
```

ClipTyper starter automatisk ved innlogging. Du kan slå det av i menyen.

## Oppdateringer

ClipTyper ser etter nye versjoner på GitHub én gang i døgnet. Du kan også velge **Se etter oppdateringer…** i menyen. Når det finnes en ny versjon, dukker **Installer ClipTyper x.y.z…** opp øverst i menyen. Appen laster da ned den nye versjonen, bytter seg selv ut og starter på nytt.

Den nye versjonen installeres bare hvis den er signert med samme sertifikat som den du har. Tilgjengelighet-tillatelsen beholdes derfor. Etter en oppdatering kan Nøkkelring spørre én gang om ClipTyper får lese passordlisten. Velg **Tillat alltid**.

## Bygge selv

Krever Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh                               # bygger ./ClipTyper.app
pkill -x ClipTyper; open ClipTyper.app
```

## Lage en utgivelse

1. Øk versjonsnummeret i `VERSION`, for eksempel `1.0.0` → `1.1.0`, og commit.
2. Kjør `./release.sh "Kort beskrivelse av hva som er nytt"`.

Skriptet bygger en universal-app (arm64 + x86_64), signerer med «ClipTyper Signing», tagger `vX.Y.Z`, pusher og legger `ClipTyper.zip` ut som GitHub Release. Uten beskrivelse lager GitHub utgivelsesnotater fra commitene.
