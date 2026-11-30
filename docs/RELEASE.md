# App Store release (iPhone, iPad and Mac)

One-time setup (needs the Apple Developer account, cannot be scripted):

1. App Store Connect → Apps → **+** → New App. Platform iOS (the Mac is added later with **Add Platform** → macOS on the same record), bundle ID `ch.skyware.notescraft`
   (register it under Certificates, Identifiers & Profiles first if it is missing), choose a SKU.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set `DEVELOPMENT_TEAM`
   (gitignored; never commit signing details).
3. Fill in the store listing for each language (English, German, French, Spanish, Italian): the text is ready in
   `docs/appstore/` (`python3 scripts/appstore_check.py` checks the limits), with the answers for the age rating,
   category and review notes in `docs/appstore/README.md`. The **privacy policy URL** is required: the text is in
   `docs/PRIVACY.md`; fill in the contact placeholders (`[contact email]`, developer name) and publish it on a
   public URL, for example the file's page on GitHub or GitHub Pages, and put the address in the `privacy_url.txt` files.
4. App Privacy: "Data Not Collected" matches the app (no backend, no analytics, no accounts).
   `Sources/NoteCraft/PrivacyInfo.xcprivacy` declares the required-reason APIs in use
   (UserDefaults `CA92.1`, file timestamps `C617.1`/`3B52.1`); update it when adding such APIs.
5. Screenshots: iPad 13" (2064×2752), iPhone 6.9" (1320×2868) and Mac (2880×1800 or 2560×1600) are required, one set per
   language. The raw shots come from `scripts/screenshots.sh` (iPad: "iPad Pro 13-inch (M5)" simulator into
   `docs/screenshots/appstore/`; iPhone: `DEVICE="iPhone 17 Pro Max" OUT=docs/screenshots/appstore-iphone scripts/screenshots.sh`)
   and, for the Mac, from the debug app's "Save Window Snapshot" (see AGENTS.md, Platforms) into
   `docs/screenshots/appstore-mac/` (the debug build fills each new document with a sample page, see
   `ScreenshotScenes.swift`; Release builds contain none of it). `scripts/store_art.py` (iPad) and
   `scripts/store_art_devices.py iphone|mac` turn them into the store images. Re-run after UI changes.
6. Export compliance is answered in `Info.plist` (`ITSAppUsesNonExemptEncryption = NO`).

Before each release:

```sh
swift test
python3 scripts/l10n.py check          # every text translated, placeholders match (docs/LOCALIZATION.md)
python3 scripts/appstore_check.py      # store text within the limits
python3 scripts/catalog.py check       # the Marketplace catalog
```

Run the iPad UI tests, and look at the app once in a language other than English (Settings ▸ Language).
Write what changed into `docs/appstore/*/release_notes.txt` in all five languages.

Each release:

```sh
# bump MARKETING_VERSION in project.yml for a new version, then
xcodegen generate
scripts/release-ios.sh        # iPhone and iPad: tests, archives, uploads; build number defaults to a timestamp
scripts/release-mac.sh        # the Mac build (Mac Catalyst), same record; its own build number
```

Then pick the processed build in App Store Connect, test it through TestFlight, and submit for review.
Review notes worth including: the app opens `.notecraft` packages from the Files app, the camera is used only
for scanning paper documents, and on the iPad drawing with a finger is off by default (Apple Pencil draws); on the iPhone and the Mac the finger or the mouse draws.
