import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// How well and how fast a full page of handwriting is read, measured with what the app uses. Run it before
// changing how the ink is drawn for Vision, what counts as sure, or what is a possible match:
//
//   NOTECRAFT_HANDWRITING=1 swift test -c release -Xswiftc -enable-testing --filter HandwritingBenchmark
//
// The pages are drawn by `HandwritingWriter`, "tidy" and "messy". The numbers are in docs/HANDWRITING.md;
// they compare one way of reading with another and do not say how a person's own writing is read.
private let on = ProcessInfo.processInfo.environment["NOTECRAFT_HANDWRITING"] != nil

private let german = """
  Heute war die Sitzung mit dem Vorstand. Wir haben über das Budget für das nächste Jahr gesprochen und
  beschlossen, dass die Werkstatt in Zürich neue Maschinen bekommt. Frau Müller schickt bis Freitag eine
  Liste der Lieferanten. Die Prüfung der Verträge dauert noch zwei Wochen, danach können wir bestellen.
  Offene Fragen: Wer übernimmt die Schulung? Wie lange läuft die Garantie? Gibt es Ersatzteile im Lager?
  Nächster Termin ist am Donnerstag um neun Uhr im grossen Saal. Bitte die Unterlagen vorher lesen und
  Änderungen direkt im Protokoll vermerken. Der Kunde möchte ausserdem wissen, ob die Anlage im Winter
  draussen stehen darf. Das Gehäuse ist geprüft, aber die Steuerung verträgt keine Feuchtigkeit. Lösung:
  ein kleines Dach oder ein beheizter Schrank. Kosten schätzen und mit Herrn Keller besprechen.
  """
private let english = """
  The project meeting started late because the train from Bern was delayed. We agreed on three goals for
  the spring release: better search, faster export and a simple way to share templates. Laura writes the
  first draft of the contract and sends it to the customer before Monday. Remember to check the invoice
  numbers, two of them were wrong last month. Questions for the workshop: what do people expect from the
  new version, which features are missing, and how much would they pay? The battery test ran for eleven
  hours without a break. Temperature stayed below forty degrees, so the housing does not need a fan. Next
  steps are to order the parts, build a second prototype and invite five users to try it. Notes from the
  lecture: energy is conserved, momentum too, but heat flows only from warm to cold.
  """

@Test(.enabled(if: on)) func handwritingBenchmark() async throws {
  wakePDFKit()
  let reader = VisionHandwriting(preferred: ["de-CH", "en-CH"])
  let vocabulary = Set((german + " " + english).split(whereSeparator: \.isWhitespace).map { Handwriting.plain(String($0)) })
  let fonts = [
    "BradleyHandITCTT-Bold", "Noteworthy-Light", "ChalkboardSE-Light", "SavoyeLetPlain", "BrushScriptMT",
    "SnellRoundhand",
  ]
  for (name, strength) in [("tidy", 0.5), ("messy", 1.0)] {
    var places = 0, sure = 0, possible = 0
    var hits = 0, wrong = 0, maybes = 0, wrongMaybes = 0
    var time = Duration.zero, pages = 0, strokes = 0
    for (number, font) in fonts.enumerated() {
      // Both languages on some page of each kind of writing, within a minute in all.
      for text in number % 2 == 0 ? [german] : [english] {
        var writer = HandwritingWriter(font: font, size: 19, strength: strength, seed: 11)
        var y = 48.0
        while y < 820 { y = writer.write(text, baseline: y) }
        let clock = ContinuousClock(), start = clock.now
        let lines = try await reader.read(writer.strokes)
        time += clock.now - start
        pages += 1
        strokes += writer.strokes.count
        let page = SearchablePage(PageReading(ink: "", reader: "", lines: lines))
        // Every longer word is searched for, also those that are not on the page: is it found in each
        // place it was written, and is it really written where it is found?
        let written = writer.words.map { (text: Handwriting.plain($0.text), bounds: $0.bounds) }
        for query in vocabulary where query.count >= 4 {
          let matches = page.matches(try #require(HandwritingQuery(query)))
          func over(_ a: Rect, _ b: Rect) -> Bool {
            let x = b.x + b.width / 2, y = b.y + b.height / 2
            return a.contains(Point(x, y)) || b.contains(Point(a.x + a.width / 2, a.y + a.height / 2))
          }
          for place in written where place.text.contains(query) {
            places += 1
            let here = matches.filter { $0.words.contains { over($0, place.bounds) } }
            if here.contains(where: \.sure) { sure += 1 } else if !here.isEmpty { possible += 1 }
          }
          for match in matches {
            let right = written.contains { place in
              place.text.contains(query) && match.words.contains { over($0, place.bounds) }
            }
            if match.sure { hits += 1; wrong += right ? 0 : 1 } else { maybes += 1; wrongMaybes += right ? 0 : 1 }
          }
        }
      }
    }
    func percent(_ a: Int, _ b: Int) -> String { String(format: "%.1f %%", Double(a) * 100 / Double(max(1, b))) }
    print(
      """
      HANDWRITING \(name): \(pages) pages, \(strokes / pages) strokes each, \(time / pages) per page
        written places found for sure \(percent(sure, places)), as possible \(percent(possible, places)), not \(percent(places - sure - possible, places)) of \(places)
        wrong among the sure hits \(percent(wrong, hits)) of \(hits), among the possible ones \(percent(wrongMaybes, maybes)) of \(maybes)
      """)
  }
}
