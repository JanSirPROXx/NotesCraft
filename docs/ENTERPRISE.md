# NotesCraft for organisations

This page is for the people who approve and deploy NotesCraft: IT, security and device management. It says
where data lives, which settings an organisation can set, and what NotesCraft deliberately does not claim.
The published privacy policy is [PRIVACY.md](PRIVACY.md); this page does not replace it.

## Where data goes

| Data | Where it is | Who can reach it |
| --- | --- | --- |
| Notebooks, whiteboards, Markdown notes, imported PDFs and images | The storage folder the person chose: on the iPad, in iCloud Drive, or in another provider the Files app shows | Anyone with access to that folder: the person, other apps the person allows, the provider, and Files |
| Recovery copies (see below) | The app's own container on the iPad, in `Application Support/NotesCraft/Recovery`. Not in the storage folder | Only NotesCraft, and the iPad's own backup if it is enabled for the device |
| Words read from handwriting, for the search (on by default; the person can switch it off, which deletes them) | The app's own container, in `Application Support/NotesCraft/Handwriting`, with complete file protection and left out of backups. Never in the storage folder or in a notebook | Only NotesCraft |
| Study progress of tape cards (which cards were answered and when they are due; never in the notebook) | The app's own container, in `Application Support/NotesCraft/Study`. Included in device backups | Only NotesCraft |
| Text of the documents in the storage folder, for the library's search (on by default, the person can switch it off, which deletes it) | The app's own container, in `Application Support/NotesCraft/Text`, with complete file protection and left out of backups; made again from the documents | Only NotesCraft |
| Readings of handwriting and of printed text in scans and pictures (search, Convert to text; on by default, the person can switch it off, which deletes them) | The app's own container, in `Application Support/NotesCraft/Handwriting`, with complete file protection and left out of backups; made again from the notebooks. Never in the storage folder or in a notebook | Only NotesCraft |
| Markdown notes written by "Save notebook as Markdown" | The storage folder, next to the notebook (a new `.md` file; an existing file is never replaced) | The same as the notebook |
| Marketplace index and downloaded packs | The app's own container, in `Application Support/NotesCraft/Marketplace` | Only NotesCraft |
| Calculator pen samples (only if the person saves them) | The app's own container | Only NotesCraft, and "Share samples" if export is allowed |
| The drawn signature (only if the person makes one) | The app's own container, encrypted while the device is locked and left out of backups | Only NotesCraft |
| Preferences and the open-document list | The app's settings on the device (`UserDefaults`) | Only NotesCraft |
| App lock settings | The app's settings on the device | Only NotesCraft |
| Organisation settings | Written by the device management system into the app's settings under `com.apple.configuration.managed`; read on the device | Only NotesCraft, and the management system that sent them |

NotesCraft has no accounts, no backend and no analytics. The app's only network traffic is the Marketplace
catalog and pack downloads (see below). Nothing that is written in a notebook is sent anywhere by NotesCraft.

### Recovery copies

When a save of a document fails (the provider is offline, the file changed on disk, the folder is gone), or
when the app leaves the foreground with a document that is still unsaved, NotesCraft writes a copy of that
document to the app's own container. While the document stays open a newer copy replaces the older one, and its
next normal save removes it. A copy that is still there when the app is started again stays until the person
restores or deletes it, also when the document is opened and saved in the meantime. The ink on a PDF is kept,
and restored, as a notebook with the pages of the PDF. The copies are written with complete-until-first-unlock file protection, so
they can be written while the iPad is locked after it was unlocked once.

NotesCraft offers the copies once after each start, when the library is in front. Restoring one saves
it as a new document next to the original, under a free name; the original is never overwritten. Deleting asks
first. Nothing is deleted silently. The store keeps at most 100 copies; beyond that a new copy is refused with a
message that asks the person to restore or delete some, and no existing copy is removed to make room.

Copies are protected only by the iPad's own file protection, as the app's other files are. They are not copied
into the storage folder, so they do not sync through iCloud Drive. They are part of the app's data, so a device
backup that includes the app includes them too.

## Settings an organisation can set

The app reads the managed dictionary at start and again whenever the system reports a change. A key that the
organisation sets wins over the person's own choice; the control for it is shown disabled with the note
"Set by your organization". Keys that are unknown are ignored, and so is a value of the wrong type, so a profile
that the app does not understand never stops it from starting.

| Key | Type | Effect |
| --- | --- | --- |
| `disableMarketplace` | Boolean | Hides the Marketplace (sidebar, menu and Settings). The app makes no request to the Marketplace at all, and no catalog is downloaded. |
| `marketplaceAddress` | String, `https://` only | The catalog address the Marketplace uses. It is locked to this value; the person cannot change it. A value that is not https with a host is ignored. |
| `disableExport` | Boolean | Hides Export (the document menu and the toolbar), Screenshot of a selection, "Copy page as text", "Save notebook as Markdown", the Copy button of Convert to text, and "Share samples" in the calculator trainer. Convert to text itself, Replace and Insert stay: they change the page inside the app. |
| `requireAppLock` | Boolean | Requires the app lock. The person cannot switch it off. `false` switches it off and locks that switch. |
| `disableRecording` | Boolean | Switches sound recording off. No recording can be started and the microphone is not asked for; recordings already in a notebook can still be played and deleted. |
| `appLockDelay` | Integer, minutes | How long the app may be away before it asks for the device's check again. The choices are 0 (immediately), 1, 5 and 15. A value between them means the next shorter one (3 is 1), so the app never waits longer than asked, and a value above 15 means 15. The person's own delay is kept when it is stricter. |

`disableExport` and `disableMarketplace` take effect in the app's screens at once; `disableExport` is also
checked where the toolbar is drawn, so the entry points do not show after a profile change.

NotesCraft does not offer a key to choose the storage folder. iPadOS does not let an app open a folder that
the person has not picked, so the first choice of the folder is the person's. Once they have chosen it, the
folder stays in the app.

### Sample property list

The managed dictionary as the device stores it. The keys are optional; any subset may be sent.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>disableMarketplace</key>
  <true/>
  <key>disableExport</key>
  <true/>
  <key>requireAppLock</key>
  <true/>
  <key>appLockDelay</key>
  <integer>5</integer>
</dict>
</plist>
```

### Sample app configuration for a management system

A management system sends the values for the app's bundle ID (`ch.skyware.notescraft`), and the device stores
them for the app under `com.apple.configuration.managed`. The example shows the request in the form of the MDM
protocol's `ManagedApplicationConfiguration` command with the same values. The outer structure depends on the
management product; the keys and their types do not.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>RequestType</key>
  <string>ManagedApplicationConfiguration</string>
  <key>Identifier</key>
  <string>ch.skyware.notescraft</string>
  <key>ManagementFlags</key>
  <integer>0</integer>
  <key>Configuration</key>
  <dict>
    <key>disableMarketplace</key>
    <true/>
    <key>marketplaceAddress</key>
    <string>https://packs.example.com/notecraft/</string>
    <key>disableExport</key>
    <false/>
    <key>requireAppLock</key>
    <true/>
    <key>appLockDelay</key>
    <integer>1</integer>
  </dict>
</dict>
</plist>
```

### Addresses and links

The app registers the `notescraft` address scheme. It is untrusted input: an address only opens a notebook that is in the
storage folder, is ignored while the app lock is on until the device unlocks it, and never imports a file. Links to web
addresses are limited to http and https. Nothing about links or addresses is sent anywhere by the app.

## What is deliberately not claimed

- **Encryption.** The app lock hides the notes on the screen and in the app switcher. It does not encrypt
  them. Files in iCloud Drive and in other folders stay readable to anyone who can open them, and to any
  process that is allowed to read them. Use the provider's and the device's encryption for that.
- **Export control is limited to the app.** `disableExport` removes NotesCraft's own export, share and
  screenshot entry points. The storage folder is visible in the Files app, and Files can share, copy, print
  or open the documents in other apps. The app cannot stop that.
- **No data loss prevention.** NotesCraft does not inspect, label or block content. Copy and paste, and
  screenshots taken by the system, are not controlled.
- **No audit log.** The app writes no record of who opened, exported or changed a document, and no record of
  managed settings being applied. The management system and the storage provider keep their own logs.
- **No remote wipe or remote lock.** The app does not erase data when a device is lost. A lost iPad is handled
  by device management (remote lock, erase) and by the provider's account.
- **Recovery copies are not a backup.** They hold only what a failed save or a departure left unsaved, and they
  are removed when that writing is saved. Back up the storage folder with the provider.
- **The Marketplace reaches the internet.** With the Marketplace on, the catalog host (GitHub by default, or the
  address the organisation sets) sees the iPad's IP address and the file asked for. With `disableMarketplace`
  set, there is no such request.
- **Handwriting is read on the device.** The search in handwriting uses the text recognition of the operating system.
  No ink, picture or word leaves the device for it. There is no managed key for it; the switch is the person's.
- **Biometrics.** The device performs Face ID, Touch ID or the passcode check. NotesCraft never sees biometric
  data and does not store the result of a check.
- **Managed settings are not a guarantee against a modified app.** The settings apply to the app as published.

## Distribution

NotesCraft is distributed through the App Store as one app for iPhone, iPad and Mac (Mac Catalyst, one bundle
ID). An organisation can:

- **Deploy the App Store app** through its device management system and Apple Business Manager (or Apple School
  Manager), as a licensed app. The management system then sends the managed configuration described above.
- **Turn the Marketplace off** with `disableMarketplace`, and set `marketplaceAddress` to its own catalog if it
  wants to offer packs of its own. A catalog is a folder of files on an https server; see
  [MARKETPLACE.md](MARKETPLACE.md).

The store listing, release notes and the App Store privacy label are described in `docs/appstore/`.
