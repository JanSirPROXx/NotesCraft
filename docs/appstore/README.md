# App Store listing

The store text for every language the app ships is here, one folder per App Store Connect locale
(`en-US`, `de-DE`, `fr-FR`, `es-ES`, `it`), one file per field. The folder layout is the one fastlane's
`deliver` reads, so it can be uploaded with that later; for now it is pasted into App Store Connect.

```sh
python3 scripts/appstore_check.py   # limits, missing fields, repeated keywords, placeholders
```

| File | Field | Limit |
| --- | --- | --- |
| `name.txt` | Name | 30 |
| `subtitle.txt` | Subtitle | 30 |
| `promotional_text.txt` | Promotional text (can be changed without a new build) | 170 |
| `description.txt` | Description | 4000 |
| `keywords.txt` | Keywords, comma-separated, no spaces | 100 |
| `release_notes.txt` | What's New | 4000 |
| `support_url.txt`, `privacy_url.txt` | Support and privacy policy URL | https |

Rules for the text: it says only what the app does today; the Calculator pen is not mentioned while
`Features.calculatorPen` is off (the 1.0 release); no other app's name appears; the terms match the
ones in the app (`Boutique` in French, `Marktplatz` in German). Keywords do not repeat words from the name or subtitle, which Apple
indexes already. When a feature changes, change all five.

The privacy policy URL points at `docs/PRIVACY.md` on GitHub, which only works while the repository is public;
otherwise publish that file on any public page and change `privacy_url.txt`.

## Answers for the forms in App Store Connect

- **Category:** Productivity (primary), Education (secondary, optional).
- **Age rating:** 4+. Answer "None" to every content question. There is no web browser, no chat and no user-generated
  content (Marketplace packs are added to the repository by pull request and contain no code).
- **App Privacy:** "Data Not Collected". The developer receives nothing; the Marketplace downloads files from a public
  host (docs/PRIVACY.md says so).
- **Export compliance:** no non-exempt encryption (`ITSAppUsesNonExemptEncryption` is `NO` in the Info.plist).
- **Privacy manifest:** `Sources/NoteCraft/PrivacyInfo.xcprivacy` (no tracking, no collected data; UserDefaults and
  file-timestamp reasons).
- **Platforms:** iPhone and iPad (one iOS version, universal) and Mac (a macOS version of the same record, built as Mac Catalyst,
  same bundle ID). Screenshots: iPad 13" (2064 × 2752), iPhone 6.9" (1320 × 2868) and Mac (2880 × 1800); each language has its own
  set (`scripts/store_art.py`, `scripts/store_art_devices.py`). Mac (Apple silicon) and Vision Pro availability of the *iOS* app stay
  unticked: the Mac has its own build.
- **Price:** paid app, one-time purchase of CHF 5 (Pricing and Availability; can be changed at any time without a
  new version). No in-app purchases, no subscriptions.
- **Copyright:** `© 2026 Skyware`.
- **Store art:** `python3 scripts/store_art.py` builds the five headline screenshots per locale from the raw
  screenshots (`scripts/screenshots.sh`) and `docs/appstore/headlines.json`, into `build/store-art/<locale>/`.
  `python3 scripts/store_banners.py` builds the product page header (3840 x 1646) and the search result image
  (3840 x 2560) from the `banner-header` / `banner-search` entries of the same file into `build/store-banners/`
  (`--guides` draws Apple's art safe areas). Upload them in Asset Library > Upload Creative Assets, then pick them
  per language under Product Page Information > Header and Search Results.

## Review notes (paste into "App Review Information")

After the Guideline 2.1 "Information Needed" message of 30 Nov 2026 the notes are longer and come with a
screen recording: use [`review-notes.md`](review-notes.md). The short text below was the first submission's.

> NotesCraft is a notebook for iPad, iPhone and Mac (Apple Pencil is recommended on iPad). It needs no account and no sign-in. Notes are saved as files in a
> folder the reviewer chooses on first launch (any folder in the Files app, for example "On My iPhone", or in Finder on the Mac).
> On iPad, drawing with a finger is off by default (Apple Pencil draws); it can be switched on in Settings ▸ Apple Pencil (turn "Apple Pencil only" off). On iPhone and Mac the finger or the mouse draws. The camera
> is used only for scanning paper documents into a notebook. The Marketplace (sidebar) downloads free themes, stickers
> and templates from a public GitHub folder; the app also contains the starter packs, so it works offline. The language
> follows the iPad and can be changed in Settings ▸ Language.

## What only the account holder can do

Create the app record, set price and availability, enter the text above, upload screenshots, answer the forms, fill
in the contact details in `docs/PRIVACY.md` (`[contact email]`, developer name and address), set
`DEVELOPMENT_TEAM` in `Config/Local.xcconfig`, archive and upload with `scripts/release-ios.sh`, and submit.
