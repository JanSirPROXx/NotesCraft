# Search in handwriting

NotesCraft reads what you write by hand, and what is printed on scanned pages and pictures, so that search can find it
and it can be turned into text. It does this on the device, with the text
recognition of the system (Apple's Vision). No ink and no word is sent anywhere.

## What it does

- The search of a document marks the words on the page, next to the matches in typed and PDF text.
- The search of the library lists pages under *In your handwriting*, from the documents that were opened on this
  device. A notebook that was never opened here has not been read.
- A word that was not read with certainty is a **Possible match**. It is never shown as a certain one, and in the
  line shown under a result such words are left out ("…").
- Settings ▸ Search ▸ **Find handwriting** switches the reading off and deletes everything that was read.

## What is read, and when

Pen strokes are read, and the print of PDF pages without a text layer and of the pictures on a page. Highlighter, tape,
shapes and stickers are not; a PDF page with its own text is searched as it is. What a strip of tape hides is read with
the rest, but it is left out of what is found, copied or converted, so peeling a strip needs no new reading. German and English are always read, next to the
languages the device is set to.

Reading a page is a second or two of work, so most of `HandwritingIndex` is about when not to do it:

- It starts three seconds after the pen was last down (one second while somebody searches), and a reading under way is
  given up when the pen comes down again.
- The page in front is read first, then its neighbours. A page that is being written on is left alone for 20 seconds
  after it was read, and between pages the reader rests as long as it worked.
- It pauses in the background, on a hot device, and in Low Power Mode unless somebody is searching.
- Only ink that changed is read again. A change of color or width is not a change of what it says. Writing and print are
  kept apart: writing on a scan does not read the scan again. A picture is read once for its file, on whatever page it is.
- One page or picture is drawn at a time, at most 2200 pixels long.

## What "sure" means

Vision can correct what it read with its knowledge of the language. That finds clearly more words, but it then
reports full confidence for all of them, also for those it guessed. Every page is therefore read twice, with and
without the correction, and a word is sure only when both readings say the same at the same place. Everything else is
a possible match, and so is a word of five letters or more that differs from the search in one letter.

## How well it works

Measured with made-up handwriting only: German and English text in six handwriting fonts, distorted by
`HandwritingWriter`, about 3,460 strokes a page. **It has not been measured with real handwriting**, so these numbers compare
one way of reading with another; they do not promise how your writing is read.

| | Tidy | Messy |
| --- | --- | --- |
| Written places found, sure | 85.6 % | 50.6 % |
| Written places found, as a possible match | 10.6 % | 28.8 % |
| Not found | 3.8 % | 20.6 % |
| Wrong among the sure matches | 0.1 % | 0.0 % |
| Wrong among the possible matches | 17.2 % | 7.5 % |

A page took about 2 seconds on the Mac the tests ran on, with nothing else going on. Time and heat on an iPad or an
older iPhone are not measured.

```sh
NOTECRAFT_HANDWRITING=1 swift test -c release -Xswiftc -enable-testing --filter HandwritingBenchmark
```

Scans and pictures were tried with one generated page (80 printed words in Helvetica): about a second on the same Mac.
Real scans, photos of paper and their quality have not been measured.

## Turning it into text

*Convert to text* (the menu of a selection), *Copy page as text* and *Save notebook as Markdown* (⋯ ▸ *Copy or save as*) use the same
reader. The rule stays: a word that was not read with certainty is never passed off as one that was. It is underlined in the
sheet, in brackets in copied text and in italics in Markdown. Words are put in order by their height on the page and then
from the left, so columns written side by side run together; the text of a PDF keeps the order of the file.

## Where the words are kept

In the app's own container (`Application Support/NotesCraft/Handwriting`), one file per document, never in the notebook or
the storage folder. The files are left out of backups and, on iPhone and iPad, encrypted while the device is locked. They can be made again at any
time from the ink. They follow a document that is renamed, moved or copied, and go when it is moved to the trash or is
gone from the folder. The published policy is [PRIVACY.md](PRIVACY.md).

## Limits

- A picture is read upright, as it is stored: words that run across it are not found.
- Vision reads lines of text; drawings and formulas are not understood. Vertical and strongly slanted writing has not
  been measured.
- `PKStrokeRecognizer` (PencilKit, iOS 27) reads strokes instead of a picture and is likely better. It can take Vision's
  place behind `HandwritingRecognizing` once the app is built with that SDK.
