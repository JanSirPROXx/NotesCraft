# NotesCraft Privacy Policy

_Effective date: 24 December 2026_

NotesCraft is a note-taking app for iPad, iPhone and Mac. It works on your device and does not collect, transmit or
share any personal data. The only time it goes online is when you open the Marketplace (see below). This
page explains what that means in detail.

## Summary

- NotesCraft has no accounts and no backend of its own.
- It contains no analytics, advertising, tracking or crash-reporting code, and no third-party SDKs.
- Your notebooks, PDFs, images and settings stay on your device or in the storage location you chose.
- The developer cannot see your content and receives no data from the app.

## What the app handles, and where it stays

**Your documents.** Notebooks, whiteboards, imported PDFs and images, and your handwriting are
stored as files in a folder you choose (on the iPad, in iCloud Drive, or with another provider that
appears in the Files app). NotesCraft reads and writes those files on your device. Search and page
navigation run on the device.

**Camera.** If you use "Scan documents" or "Take photo", the app asks for camera access to put
paper documents or a photo into a notebook. Scans are made with Apple's document scanner; a photo is
taken with the system camera. Both are processed on the device, saved only into the notebook you are
working in, and not added to your Photos library. Photos and pictures you insert are reduced to at most
2400 pixels on their long side, and their metadata, including the location where they were taken, is
removed before they are stored. Camera access is requested at that moment and can be revoked in Settings.

**Photos.** When you insert a picture, the app uses Apple's photo picker. NotesCraft only receives
the pictures you select and does not get access to the rest of your library.

**Signature.** If you draw a signature to sign forms, it is stored on this device only, encrypted while
the device is locked and left out of backups. It is placed on a page only when you choose to, and
**Manage signature** deletes it.

**Search inside documents.** So that the library can search all your documents at once, NotesCraft keeps a copy of
their text (typed text, the text of PDFs and of text files) in the app's own storage on your device, outside the
folder you chose. It is made on your device, never sent anywhere, left out of backups, and on an iPhone or iPad encrypted
while the device is locked. The text of a document that you delete goes with it. **Settings, Search inside documents**
switches this off and deletes the copy.

**Search in handwriting.** So that search can find what you wrote by hand, NotesCraft reads the handwriting of
the notebooks, whiteboards and annotated PDFs you open. This happens on your device, with the text recognition
that is part of the system; neither your ink nor the words are sent anywhere. The words that were read, and their
place on the page, are kept in the app's own storage on your device, outside the folder you chose. They are not
part of the notebook, so sharing a notebook does not share them, they are left out of backups, and on an iPhone or
iPad they are encrypted while the device is locked. They go away when you move the document to the trash or it is
no longer in your folder. **Settings, Find handwriting** switches the reading off and deletes everything that was read.

**Study progress.** The study of tape cards keeps, for each notebook you have studied on this device, which cards were answered and when they are due. It is kept in the app's own storage on your device, outside the folder you chose, not in the notebook, so sharing a notebook does not share it. It is included in device backups, because it is your progress and cannot be made again. Deleting the notebook does not delete it; it is only ever read and written by the app.

**Recovery copies.** If saving a document fails, or the app leaves the screen with a document that is not
saved, NotesCraft keeps a copy of that document in the app's own storage on your device, outside the folder
you chose. The copy is offered to you again when you open the app; you can restore it as a new document or
delete it. It is removed when that writing is saved normally. Copies are not sent anywhere.

**Recordings.** Sound is recorded only when you start a recording in a notebook, and it stops when you stop it.
The microphone is asked for the first time you start one. The recording is stored in the notebook, in the same
folder as the notebook (and therefore in iCloud Drive or another provider you chose), and it is kept in the app's
own storage on the device until it is in the notebook. NotesCraft sends nothing anywhere and makes no transcription:
no speech is recognised, and no sound leaves the device unless you share the audio yourself through the share sheet.

**Settings.** Preferences such as the selected pen, colours, scribble and layout options, and your
last reading position in each document are kept in the app's local settings on the device.

**App lock.** If you turn on the app lock, the device checks you with Face ID, Touch ID or your passcode before
NotesCraft shows your notes again. NotesCraft receives only the result of that check. It never sees biometric
data. The app lock hides the notes on the screen; it does not encrypt them.

**Organisation settings.** If an organisation manages NotesCraft, its device management can set the
Marketplace on or off, its address, whether export is offered, the app lock, and whether sound can be recorded. The device gives these
values to NotesCraft, which reads them on the device and does not send them anywhere. See docs/ENTERPRISE.md.

**Outline and links.** The outline, the links on your pages and the notebook they point to are stored in the notebook
file, in your folder, like the rest of the page. The index behind Open Quickly lives in memory while its sheet is open
and is never written to disk. Addresses (`notescraft://`) are made and read on this device; the app sends nothing. A web
link opens in your browser when you follow it, and nothing is fetched by the app itself.
Sticky notes are part of the notebook file, like the ink and typed text on the page. They are not sent anywhere and nothing about them is kept outside the document.

## Marketplace

The Marketplace offers free themes, stickers, page templates and planners. When you open it, the app
downloads the list of packs from a public web address (by default a folder of the project's public
repository on GitHub), and it downloads a pack when you tap Get. Nothing you have written, no document
and no identifier of you or your iPad is sent: the requests only ask for the list, a preview picture or a
pack file. As with any web request, the server that hosts the files (GitHub, or the address you set in
Settings) sees the IP address of your connection and the file asked for, and handles it under its own
privacy policy. The app stores no cookies, has no account and does not follow you across sites. Every
downloaded pack is checked against a size and a checksum from the list and contains no code. A set of
starter packs is part of the app, so the Marketplace also works without a connection, and the rest of the
app never goes online.

## Storage providers

If you keep your documents in iCloud Drive, OneDrive or another cloud provider, that provider
stores and syncs the files according to its own terms and privacy policy. NotesCraft does not
contact these services itself; the system's file coordination does the syncing.

## Sharing and export

When you export a PDF or share a document, the data goes to the place you choose in the system
share sheet (for example Mail, Messages or another app). That is always an action you start, and
NotesCraft does not send anything on its own.

An exported PDF can hold the words that were read from your handwriting and from scanned pages as invisible text, so that it can be
searched. The export sheet has a switch for it. Whoever gets the file can read these words. Words that tape or a folded note hides are
left out, and so are words that were not read with certainty.

**Export handwriting** (Settings, Storage) makes one file of the pen strokes in the documents you choose, meant for
training the reading of handwriting. It leaves out titles, typed text, pictures and PDF pages, but whoever
gets the file can read what you wrote by hand, signatures included. The app does not send it anywhere: it goes
only where you share it, and the app's own copy is deleted when you leave that screen.

**Text from handwriting.** *Convert to text* reads the selected writing on the device and puts the text on the
page, next to the writing, or on the clipboard, as you choose. *Copy page as text* puts the text of a page on the
clipboard; *Save notebook as Markdown* writes one `.md` file next to the notebook in the folder you chose, and
never replaces a file. Scanned pages and pictures are read on the device in the background, the same way as
handwriting, and what is read of them is kept in the app's own container, not in your folder. Copying and saving
text leave the app, so they are not offered where the organization has turned export off.

## Data we collect

None. The developer receives no data from the app, so there is nothing to store, sell, share or
delete, and the App Store privacy label is "Data Not Collected". The only web requests are the
Marketplace downloads described above, which go to the host of the files, not to the developer.

## Children

NotesCraft does not collect data from anyone, including children.

## Your rights

As no personal data is processed by the developer, there is no data to access, correct or delete on
our side. Your files are yours: you can view, move or delete them at any time in the Files app.

## Changes

If this policy changes, the new version will be published at the same address with a new effective
date. Changes that affect data handling will be described in the app's release notes.

## Contact

Questions about this policy: **hello@skyware.ch**

**Skyware, Switzerland**
