# Calculator Pen – Konzept und Plan

Status: Phase 0 und 1 erledigt, Phase 2 als Template-Erkenner geliefert (an echter Handschrift noch nicht gemessen), dazu ein
vortrainiertes Netz als Alternative (Phase 2b, an Stiftdaten fremder Schreiber gemessen),
siehe Abschnitt 12.
Ersetzt den Abschnitt "Calculator pen" in [`IDEAS.md`](IDEAS.md).

Ziel: Ein eigener Stift in der Toolbar. Wer damit eine Rechnung schreibt und `=` setzt, bekommt das Ergebnis
dahinter geschrieben, wie im Rechner der iPad-App (Math Notes). Die Rechnung leuchtet kurz auf, drei Punkte
laufen, dann steht das Ergebnis da.

## 1. Entscheidungen

| Thema | Entscheidung | Folge |
| --- | --- | --- |
| Erkennung | On-device, eigenes Core-ML-Modell für Zeichen, feste Grammatik, eigener Parser | Kein Backend, offline, deterministisch, Privacy-Label bleibt "Data Not Collected". Wir brauchen eigene Trainingsdaten (siehe 6). |
| Umfang v1 | Arithmetik **und** Variablen/Gleichungen | Mehr Zeichen (Buchstaben), kleine Algebra-Engine. Arithmetik wird zuerst fertig und ist als Beta nutzbar. |
| Ergebnis | `TextBox`, verknüpft mit den Rechen-Strichen | Neuberechnen bei Änderung, Export, Suche und Lasso kommen ohne Extra-Arbeit. |
| Notation | Englisch: `.` ist Dezimalpunkt, `×` und `÷` (auch `/`, Bruchstrich) | Kein mehrdeutiges "1.000". Siehe 7 für das, was bewusst nicht unterstützt wird. |
| Farbe | Eigene Stiftfarbe, Standard Blau, änderbar | Die Farbe ist nur Optik. Was gerechnet wird, bestimmt das **Tool-Tag** der Striche, nicht die Farbe. |

**Leitplanken:** `Plan.md`, `AGENTS.md`, `docs/PARITY.md` und `docs/PRIVACY.md` schließen "AI features" und Backend aus.
Ein gebündeltes On-device-Modell ist weder Backend noch Dienst, aber die Formulierungen müssen in Phase 0
angepasst werden, sonst widerspricht die Doku dem Code ("no AI features" → "no cloud or account features, one
bundled on-device recognizer for the calculator pen"). `PARITY.md` führt "math assist" aktuell als Out-of-scope.

## 2. Was die Codebasis schon hergibt (Befunde)

- **Striche tragen ein Tool-Tag.** `Stroke.tool` ist ein `InkTool`. Ein neuer Fall `.calculator` trennt Rechen-Striche
  sauber von allem anderen. Das löst "nur Striche des Calculator-Pens gehören zur Rechnung" an der Wurzel.
- **Neue Tools tauchen automatisch auf.** `ToolbarLayout(storedOrder:…)` hängt neue `InkTool`-Fälle ans Ende an,
  auch bei angepasster Leiste. `ToolbarLayoutTests` und `ToolbarLayout.standard` müssen angepasst werden.
- **Kein Zeitstempel pro Sample.** `Sample` hat nur Punkt, Druck, Neigung. `IDEAS.md` geht davon aus, dass Timing
  gespeichert ist; das stimmt nicht. Reihenfolge in `page.strokes` ist chronologisch, das reicht für v1. Zeit
  zwischen zwei Strichen ist zur Laufzeit (Pen-up) bekannt. Falls das Modell Timing braucht, kommt ein optionales
  `Stroke`-Feld nur für Calculator-Striche dazu (abwärtskompatibel).
- **Einstieg am Pen-up.** `NativeCanvas.swift` ruft am Ende `configuration.onStroke(stroke)` (nach dem Muster bei
  `case .pen, .highlighter, .shapes`). Dort hängt sich der Calculator ein, ohne die Zeichen-Pipeline zu ändern.
- **Räumlicher Index existiert.** `SpatialIndex` (Quadtree, `Editing.swift`) für "was liegt neben dem `=`".
- **Text-Objekte können Schriftart.** `TextBox` hat `fontName`, `size`, `color`, `rotation`; Renderer und PDF-Export
  zeichnen sie schon. Ergebnis als `TextBox` kostet keinen neuen Render-Pfad.
- **Undo sind Snapshots** (`history.undo: [NotebookPackage]`). Das Ergebnis muss sich in den Undo-Schritt des `=` einfügen.
- **Dateiformat (entschieden in Phase 0):** Ein unbekannter `InkTool`-Wert würde in älteren App-Versionen die ganze
  Seite unlesbar machen. Deshalb gibt es `InkTool.calculator` nur als **Werkzeug in der Leiste**. Der Strich selbst
  ist ein normaler `pen`-Strich mit dem optionalen Feld `calculator: true`. Ältere Versionen zeigen ihn als
  gewöhnliche Tinte und ignorieren den Marker. Die Zeichen-Pipeline bleibt dadurch unverändert: Der Canvas bekommt
  `.pen` und ein Flag, und der abgelegte Strich ist identisch mit dem gezeichneten (der schnelle Anhänge-Pfad des
  Seiten-Caches vergleicht beide).

## 3. Ablauf aus Nutzersicht

1. Calculator-Pen in der Toolbar wählen (Tippen auf das gewählte Tool öffnet die Einstellungen, wie bei den anderen).
   Tinte ist standardmäßig blau.
2. Rechnung schreiben, z. B. `12 × 3 + 4 =`.
3. Beim `=`: Die erkannte Rechnung **leuchtet auf** (Glow plus kurzer Lichtstreifen von links nach rechts).
   Das sagt "erkannt" und zeigt gleichzeitig, **welche Striche** zusammengefasst wurden.
4. Hinter dem `=` laufen **drei Punkte** (Lade-Animation) auf der Grundlinie der Schrift.
5. Die Punkte blenden in das Ergebnis über (`40`), in Handschrift-Font, in Stiftfarbe, passend groß.
6. Spätere Rechnungen auf der Seite bleiben unabhängig; Tippen auf ein Ergebnis zeigt, wie gelesen wurde (siehe 8).

Zustände eines Ergebnisses: `pending` (Punkte) → `done` | `uncertain` (kein sicherer Treffer: kein Ergebnis, sondern
ein kleines `?` mit Korrekturmöglichkeit) | `stale` (Eingabe wurde geändert, wird neu berechnet).

## 4. Architektur

```
Pen-up (calculator stroke)
  → CalculatorTrigger     billiger geometrischer Vortest: könnte das ein "=" sein? Sonst Abbruch.
  → Gatherer              welche Striche gehören zur Rechnung (Abschnitt 5)
  → SymbolRecognizer      Segmentieren + Zeichen klassifizieren (Core ML, Abschnitt 6)
  → LayoutAnalyzer        Beziehungen: rechts, hochgestellt, Bruch, Wurzel, Klammer
  → Parser                AST aus Zeichen + Beziehungen, Grammatik als Filter
  → Evaluator / Solver    exakte Arithmetik, Variablen, Gleichungen
  → ConfidenceGate        sicher? sonst "?" statt falschem Ergebnis
  → ResultPlacer          TextBox mit Verknüpfung, Undo-Schritt, Persistenz
```

| Baustein | Ort | Hinweis |
| --- | --- | --- |
| Parser, Evaluator, Solver, Grammatik, Gatherer, LayoutAnalyzer | `Sources/NoteCraftCore/Calculator/` | Reines Swift, mit `swift test` auf macOS testbar. |
| `ExpressionRecognizing` (Protokoll), `FixedRecognizer`, `NoModelRecognizer` | Core, `Calculator/Reading.swift` | Tests und Phase 1 laufen ohne Modell. In Phase 2 wird das Protokoll auf Zeichen mit Alternativen verfeinert. |
| `CoreMLSymbolRecognizer`, Modell `.mlpackage` | `Sources/NoteCraft/` | Nur dünner Wrapper, keine Logik. |
| `CalculatorEngine` (Actor), Debounce, Abbruch | `Sources/NoteCraft/` | Alles Schwere außerhalb des Main-Actors. |
| Glow, Punkte, Ergebnis-Einblendung | `NativeCanvas.swift` / eigene Datei | Core-Animation-Layer im `inkOverlay`, siehe 8. |
| Tool, Farbe, Einstellungen | `Workspace.swift`, `QuickBar.swift`, `Settings.swift`, `Preferences` | Neuer Key `calculatorColorHex`, Standard `InkColor.blue`. |

## 5. Zuordnung: welche Striche gehören zu welcher Rechnung

Das ist die kritischste Funktion neben der Erkennung selbst.

**Kandidaten** sind nur Striche mit `tool == .calculator`, die zu **keiner** bestehenden Berechnung gehören
(`strokeIDs` in einer verknüpften `TextBox`). Normale Stifte, Highlighter, Bilder, Textfelder und bereits gelöste
Rechnungen sind damit von vornherein draußen, egal welche Farbe sie haben.

**Auslöser:** Das `=` am Ende. Es besteht aus zwei kurzen waagerechten Strichen (oder einem durchgehenden Zug).
Gerechnet wird nur, wenn das `=` das **rechteste** Zeichen seiner Zeile ist. Steht rechts davon noch Calculator-Tinte
(z. B. `10 = 2x + 2`), ist es eine Gleichung, kein Auslöser.

**Zusammenfassen** in zwei Durchgängen:

1. *Zeilenband:* Vom `=` nach links Striche einsammeln, die im vertikalen Band der Zeile liegen (Bandhöhe aus der
   medianen Zeichenhöhe). Der erlaubte Abstand zwischen Zeichen ist **adaptiv** (Vielfaches der medianen
   Zeichenbreite und des bisherigen Abstands), nicht ein fester Wert in Punkten, damit große und kleine Schrift
   gleich gut funktionieren.
2. *Struktur:* Striche anhängen, die an einem Strukturzeichen hängen: Zähler und Nenner im horizontalen Umfang eines
   Bruchstrichs, Inhalt unter dem Wurzeldach, Hochgestelltes rechts oben an einem Zeichen. Diese liegen außerhalb des
   Zeilenbands, gehören aber dazu.

**Harte Grenzen:** das Ergebnis-`TextBox` einer früheren Rechnung, bereits gelöste Striche und ein Zeilenabstand
größer als etwa 0.8 Zeilenhöhen. Dadurch gilt in `2+2= 4  3+3=` das `3+3` als eigene Rechnung.

**Mehrdeutigkeit** ("5      2+2="): Es gewinnt die Aufteilung, die sich als gültiger Ausdruck lesen lässt und die
näheren Striche nimmt. Der **Glow zeigt genau die gewählten Striche** – eine falsche Zuordnung ist sofort sichtbar
und über das Korrektur-Popover reparierbar.

**Tests (Core, synthetische Layouts):** mehrere Rechnungen nebeneinander und untereinander, Bruch mit langem Zähler,
Hochgestelltes, Wurzel, Rechnung neben einer fremden Zeichnung, Rechnung direkt neben einem früheren Ergebnis,
große und kleine Schrift in einer Zeile.

## 6. Erkennung: Genauigkeit ist die Kernfrage

**Ehrlich vorweg:** "Keine Fehler" kann kein Erkenner garantieren, auch der von Apple nicht. Allgemeine
Mathe-Erkennung ist weit davon entfernt (die CROHME-Wettbewerbe liegen auf Ausdrucksebene grob bei 50–70 %). Aber
wir lösen ein viel engeres Problem: ein **kleiner, fester Zeichensatz**, Online-Daten (Striche mit Reihenfolge, nicht
Pixel), harte Grammatik. Dort sind sehr hohe Quoten erreichbar. Entscheidend ist, dass ein Fehler **nie still ein
falsches Ergebnis liefert**.

Fünf Schichten, die zusammen die Fehlerrate drücken:

1. **Geschlossenes Alphabet.** v1: `0–9 + − × ÷ / = ( ) . , ^ √ %`, Bruchstrich, Buchstaben `x y` (dann `a b c n`).
   Plus eine Klasse "kein Zeichen" gegen Kritzeleien.
2. **Online-Daten.** Jeder Strich ist schon getrennt, Segmentierung ist nur "welche 1–4 Striche bilden ein Zeichen".
3. **Grammatik als Korrektor.** Mehrere Lesarten pro Zeichen (Beam Search), gewählt wird die beste **gültige** Lesart.
   `1 7` vs. `1 + 7` oder `5` vs. `S` werden durch den Kontext oft entschieden.
4. **Konfidenz-Schranke.** Ist die beste Lesart nicht klar besser als die zweitbeste oder gibt es keine gültige
   Lesart, wird **nichts gerechnet**: `?` statt falschem Ergebnis. Lieber eine Rückfrage als eine falsche Zahl.
5. **Sichtbar und korrigierbar.** Tippen auf das Ergebnis zeigt die gelesene Rechnung gesetzt (z. B. `12 × 3 + 4`),
   mit Alternativen und Tastatur-Korrektur. Eine Korrektur ersetzt das Ergebnis und wird (lokal) als Trainingsbeispiel
   gemerkt.

**Messbare Ziele** (Zielwerte, in Phase 2 am echten Korpus zu prüfen, keine Zusage):
Symbolebene ≥ 99.5 %; Arithmetik-Ausdrücke ≥ 98 % bei fremder Schrift, ≥ 99.5 % bei der eigenen Schrift nach
Personalisierung; falsches Ergebnis ohne `?` < 0.5 % der Rechnungen.
Release erst, wenn der Benchmark im CI diese Schwellen hält.

**Modell:** Kleiner Symbol-Klassifikator auf Strich-Sequenzen (um 64 resampelte Punkte pro Zeichen, normalisiert, dazu
Größe und Position relativ zur Zeile; nötig für `.` vs. `0` vs. `o`, `-` vs. Bruchstrich, `1` vs. `l`), eventuell mit
kleinem Raster-Zweig. Größenordnung: unter 1 MB, wenige Millisekunden. Segmentierung per DP/Beam über
zeitlich geordnete Striche. Ein End-to-End-Modell (Striche → LaTeX) ist flexibler, aber schlechter zu begrenzen und
größer; es kommt nur in Betracht, falls der Umfang später in Richtung Integrale/Grenzwerte wächst.

**Apples `PKStrokeRecognizer` (WWDC26, iOS 27):** Text-Erkennung on-device, aber Mathe wird in der Session nicht
erwähnt, es gibt keine Konfidenz, keine Alternativen pro Strich, und die App unterstützt ab iOS 17. Kein Fundament,
höchstens ein Test in Phase 0 als zweite Meinung für Ziffern.

**Trainingsdaten:** Der größte Online-Datensatz (Google MathWriting) steht unter **CC BY-NC-SA 4.0** (nicht
kommerziell, Share-Alike). Ein darauf trainiertes Modell in die App zu packen ist ein Lizenzrisiko, sobald die App
kommerziell wird. CROHME ist Forschungsdaten. Plan: **eigener Korpus** mit einem **Trainer-Bildschirm** in der App
(Zeichen und Ausdrücke mit Soll-Text schreiben, lokal als JSON speichern), von dir und weiteren Schreibern, dazu
Augmentierung (Neigung, Jitter, Tempo). Größenordnung grob 10–20 Tausend Zeichen von 15–30 Schreibern; das ist eine
Schätzung und wird an der Lernkurve geprüft. Training mit PyTorch in `scripts/` (außerhalb der App), Export mit
`coremltools`, Skript und Korpus-Format dokumentiert und deterministisch wie `scripts/catalog.py`.

**Personalisierung (Phase 4):** Bestätigte oder korrigierte Zeichen werden als Beispiele deiner Schrift gespeichert;
bei unsicherer Klassifikation zieht ein Nächste-Nachbarn-Vergleich gegen diese Beispiele nach. Das ist der
wirksamste Hebel Richtung "praktisch fehlerfrei" für den eigenen Gebrauch.

## 7. Rechnen und Notation

**Exakte Arithmetik**, nicht `Double`: rationale Zahlen/`Decimal`, damit `0.1 + 0.2 = 0.3`. Weder `NSExpression`
(Abstürze bei ungültiger Eingabe, Gleitkomma) noch Fremdbibliotheken. Eigener Parser mit Rekursion/Precedence.

- Punkt-vor-Strich, Klammern, unäres Minus, Potenz rechtsassoziativ, Wurzel, Bruch, implizite Multiplikation
  (`2(3+4)`, `2x`).
- **Prozent** wie der iPad-Rechner: `50 + 10%` = 55 (Prozent vom linken Operanden). Verhalten wird mit Tests festgenagelt.
- Division durch 0, Überlauf, Unendliches: kein Ergebnis, sondern kleine Meldung ("undefined").
- **Ausgabe:** Punkt als Dezimaltrenner, bis 10 gültige Stellen, `≈` bei gerundeten Werten (Tippen zeigt den exakten
  Bruch, z. B. `1/3`).

**Notation (englisch):** `.` ist immer der Dezimalpunkt, also ist `1.000` immer 1. Ein Komma ist nur als
Tausendertrenner erlaubt, wenn genau drei Ziffern folgen (`1,000` = 1000); in jeder anderen Stellung (z. B. `1,5`)
ist es nicht lesbar und löst die Konfidenz-Schranke aus, mit dem Vorschlag `1.5` im Korrektur-Popover.
Absichtlich **nicht** in v1: `:` als Division (Verhältnis-Mehrdeutigkeit), `,` als Dezimaltrenner. Das kann später
eine Einstellung werden.

**Der Malpunkt `·`** gilt als Mal, wenn er in halber Höhe zwischen zwei Operanden steht (`2·3`), und als Dezimalpunkt,
wenn er auf der Zeile steht (`2.3`). Entschieden wird an der Höhe über dem Fuß der Nachbarziffern, in Bruchteilen
einer Ziffernhöhe (`LineReader.decimalDotLevel` 0,22 und `timesDotLevel` 0,30). Dazwischen ist es niemandes Wahl:
beide Lesungen bleiben, die Lesung gilt als unsicher und endet als `?`. Gemessen an einer echten Schrift (28 Punkte
zwischen zwei Ziffern aus 133 Goodnotes-Seiten): Dezimalpunkte bei 0 bis 0,2, Malpunkte bei 0,3 bis 0,6, dazwischen
einer. Ein Punkt ist ein eigenes Symbol und wird nicht in die Nachbarziffer eingelesen, außer als Punkt eines `÷`
(mit Balken). Ob die Schwellen für andere Hände passen, zeigt sich erst an deren Seiten.

**Das kleine `x`:** Zwischen zwei Operanden (`3 x 4`) gilt es als Mal, sonst als Variable (`2x + 2`). Wo beides
passt, wird die Lesart markiert (im Popover sichtbar), nicht geraten. Ein Kreuz-`×` (symmetrisch, kleiner, auf
Mittelhöhe) und ein Buchstaben-`x` (Grundlinie) sind getrennte Klassen im Modell.

**Variablen und Gleichungen (Phase 3b/3c):**
- *Definition:* `x = 5` ohne Auslöser am Ende speichert `x` für diese Seite (nur für Rechnungen nach/unter der Definition).
- *Auflösen:* `10 = 2x + 2`, danach `x =` löst nach `x`. Kontext sind Gleichungen **auf derselben Seite**, die `x`
  enthalten; die nächstgelegene davor gewinnt, mehrere eindeutige bilden ein Gleichungssystem.
- *Engine:* nur ein Unbekannter bis Grad 2 in geschlossener Form (linear, quadratisch) und lineare Systeme per
  Gauß mit rationalen Zahlen. **Kein** vollständiges CAS. Integrale, Grenzwerte, Summen, Matrizen sind nicht Teil von v1.
  Sie würden eine eigene Engine und deutlich mehr Erkennungs-Risiko bedeuten.

## 8. Oberfläche und Animation

**Toolbar:** neues Tool "Calculator" (Symbol z. B. `plus.forwardslash.minus`, Name noch offen). Quick Bar zeigt
Farben des Calculator-Pens, Standard Blau. Einstellungen beim erneuten Tippen: Farbe, Stärke, "Rechnung nach Änderung
neu berechnen", Bestätigungs-Anzeige.

**Glow beim Erkennen:** `CAShapeLayer` aus den Umrissen der gewählten Striche, Farbe = Stiftfarbe, Schatten-Radius
0 → ~12 pt → 0 in 0.5–0.7 s, dazu `CAGradientLayer` als Maske für den Lichtstreifen. Läuft im `inkOverlay`, liegt in
Seitenkoordinaten (folgt Zoom und Scrollen von selbst), **verändert weder Kacheln noch Seitenmodell** und löst keine
SwiftUI-Zustandsänderung pro Frame aus. Mit "Bewegung reduzieren" nur ein weiches Ein- und Ausblenden.

**Drei Punkte:** drei `CALayer` mit versetzter Skalierung/Deckkraft (`CAKeyframeAnimation`), an der Grundlinie rechts
vom `=`. Weil das Modell auf dem Gerät in Millisekunden antwortet, bekommen die Punkte eine **Mindestanzeigezeit**
(etwa 0.4–0.6 s), sonst blitzen sie nur auf. Feinabstimmung am echten iPad.

**Ergebnis:** Überblendung der Punkte in den Text, kurzes Aufdecken von links nach rechts. Schrift: ein
mitgelieferter oder System-Handschrift-Font; Größe aus der medianen Ziffernhöhe der eigenen Schrift, Grundlinie aus
der des `=`. Später optional "in deiner eigenen Schrift" (Ziffern aus deinen Strichen wiederverwenden).

**Unsicher:** Kein Glow-Erfolg, sondern ein weiches orangenes Pulsieren der Striche und ein `?` an der
Ergebnis-Stelle. Tippen öffnet das Korrektur-Popover.

**Korrektur-Popover (Tippen auf Ergebnis oder `?`):** gelesene Rechnung gesetzt, bis zu 3 Alternativen, Textfeld zum
Korrigieren, "Neu lesen", "Ergebnis löschen". Das macht aus einem Fehlschlag einen Tipp statt eines unbrauchbaren
Features.

**Undo:** Das Ergebnis wird in den Undo-Schritt des `=` eingefügt (ein Undo entfernt `=` und Ergebnis). Kommt das Ergebnis
erst, nachdem schon weitergezeichnet wurde, ist es ein eigener Schritt. Ein laufender Rechenauftrag wird bei Undo
abgebrochen.

## 9. Datenmodell

- `InkTool.calculator` (nur Werkzeug); `Stroke.calculator: Bool` (optional gespeichert), Farbe frei wählbar.
- `TextBox.calculation: CalculationLink?` (optional, fehlt in alten Dateien): `strokeIDs`, kanonischer Ausdruck
  (z. B. `12*3+4`), `state` (`done` | `uncertain`), `recognizerVersion`. Ein Feld `kind`
  (`result` | `definition` | `equation`) kommt mit Phase 3b, wenn es gebraucht wird.
- Beim Öffnen wird **nichts neu gerechnet**; gespeicherte Ergebnisse bleiben, auch wenn sich das Modell ändert.
  `recognizerVersion` erlaubt ein bewusstes "Neu lesen".
- **Randfälle:** Eingabe-Striche radiert oder verschoben → Ergebnis wird `stale`, neu berechnet oder entfernt;
  Lasso verschiebt nur Striche oder nur das Ergebnis → Verknüpfung prüfen und Position nachziehen; Kopieren in
  Elements/andere Seite → Verknüpfung bleibt nur, wenn Striche und Ergebnis zusammen kopiert werden.
- `docs/FORMAT.md` bekommt die neuen optionalen Felder; Tests für Round-Trip und Alt-Dateien.

## 10. Performance (laut CLAUDE.md Pflicht)

- Beim Schreiben läuft **nichts** außer dem billigen Vortest am Pen-up; die Zeichen-Pipeline bleibt unberührt.
  Voll erkannt wird nur, wenn der letzte Strich wie das Ende eines `=` aussieht.
- Kandidaten kommen aus einem Index der Calculator-Striche der Seite plus `SpatialIndex`-Abfrage um das `=`; nie
  O(n·m) über die Seite. Inferenz und Parsen im Actor, Ergebnis per `await` zurück auf den Main-Actor.
- Neuer Calculator-Strich innerhalb der Wartezeit (~0.3 s) bricht einen laufenden Versuch ab (der Nutzer schreibt noch).
- **Budgets:** Auslöser → Glow < 50 ms; Auslöser → Ergebnis p95 < 400 ms auf einem aktuellen iPad (harter Timeout 4 s
  → `?`). Gemessen mit einer vollen Seite (≥ 1600 Striche, 20 Rechnungen), analog `ScribblePerformanceTests`.

## 11. Tests

- **Core (`swift test`):** Parser/Evaluator-Tabelle mit hunderten Fällen (Precedence, Prozent, Division durch 0,
  große Zahlen, Notation, Mehrdeutigkeiten), Gatherer-Layouts (Abschnitt 5), Solver (linear, quadratisch, Systeme),
  Round-Trip der neuen Felder.
- **Erkennungs-Benchmark:** Gold-Korpus (Striche + Soll-Text) als Fixtures; Test schlägt unter den Schwellen aus
  Abschnitt 6 fehl. Der Korpus wächst über die "Falsch gelesen"-Meldung im Popover (lokal, nichts verlässt das Gerät).
- **App/UI:** Tool in der Leiste, Standardfarbe Blau, Farbwechsel bleibt erhalten, Ergebnis erscheint, Undo.
- **Performance:** volle Seite, siehe 10.
- **Auf dem iPad (du):** Gefühl von Glow, Punkten und Timing, echte Handschrift, Pencil. Wie bei der Tinte lässt sich das
  hier nur synthetisch prüfen; die Abnahme machst du am Gerät.

## 12. Phasen

| Phase | Inhalt | Fertig, wenn |
| --- | --- | --- |
| 0 – Klärung (klein) | Doku-Leitplanken anpassen, Format-Kompatibilität entscheiden, `PKStrokeRecognizer`-Test auf Ziffern, Daten-Plan | Entscheidungen im Repo festgehalten |
| 1 – Gerüst ohne Modell (mittel) | Tool + Farbe + Einstellungen, `=`-Vortest, Gatherer, Parser/Evaluator für Arithmetik, `TextBox`-Verknüpfung, Glow + Punkte, Popover mit Tastatur-Eingabe, `FixtureRecognizer` | Kompletter Ablauf läuft auf Fixtures; Tests grün |
| 2 – Modell v1 (groß) | Trainer-Bildschirm, Korpus, Trainings-Skript, Core-ML-Modell für Ziffern/Operatoren, Segmentierung, Konfidenz-Schranke | Benchmark-Schwellen erreicht; **Beta möglich** |
| 3 – Struktur und Algebra (groß) | 3a Brüche, Potenzen, Wurzeln, Klammern, Prozent · 3b Variablen, Definitionen · 3c Gleichungen auflösen, Systeme | Je Teil eigener Benchmark-Block grün |
| 4 – Feinschliff (mittel) | Personalisierung, Neuberechnen bei Änderung, Randfälle (Lasso, Elements), Split View/Slide Over | Auf dem iPad abgenommen |

Jede Phase wird in kleinen Conventional-Commits geliefert (`feat:`, `test:`).

**Phase 0 erledigt:** Leitplanken in `Plan.md`, `AGENTS.md`, `PARITY.md` und `PRIVACY.md` angepasst, Format in
`FORMAT.md` festgehalten (Abschnitt 2). Der `PKStrokeRecognizer`-Test entfällt vorerst: Er braucht das iOS-27-SDK,
installiert ist 26.1. Er bleibt eine optionale zweite Meinung für Ziffern, sobald das SDK da ist.

**Phase 1 ist erledigt, bewusst als Gerüst ohne Erkennung:** Ohne Modell kennt die App keine Zeichen. Der echte
Recognizer (`NoModelRecognizer`) meldet "nicht erkannt", das Ergebnis wird also zum `?`, und das Korrektur-Sheet
erlaubt die Eingabe der Rechnung per Tastatur (die dann ausgerechnet wird). Eine geratene Zahl gibt es nie.

Gebaut und getestet (360 Core-Tests, 3 iPad-UI-Tests):
- Werkzeug "Calculator" in der Leiste (nach "Text", vor "Read only"), eigene Farbe (Standard Blau, im Quick Bar
  änderbar) und Stärke; Striche tragen `calculator: true` und sind sonst normale Stift-Striche.
- Exakte Arithmetik, englische Notation, Prozent wie der iPad-Rechner, `undefined`/`too large` bei Division durch 0
  und Überlauf, 5000 zufällige Eingaben ohne Absturz.
- `=`-Erkennung (zwei flache, übereinanderliegende Striche, der zweite eben geschrieben), Zusammenfassen der Striche
  (nur Calculator-Tinte, adaptives Zeilenband, adaptive Lücke, gelöste Rechnungen und Antworten als Grenzen, Text
  rechts vom `=` heißt Gleichung), Schrift von 6 bis 90 pt, volle Seite mit 1800 Strichen: 50 Anfragen unter einer Sekunde.
- Abstände an echter Schrift gemessen (768 `=` auf 133 echten Seiten, ausgewertet mit dem Seitentest
  `RealPageAuditTests`): Vor einem `=` bleibt Luft. Der nächste Strich links steht 0,25 bis 3 Ziffernhöhen entfernt,
  bei 28 von 100 sind es 1,5 oder mehr; innerhalb einer Zeile sind zwei Nachbarn meist näher als 1,5. Deshalb gilt
  `gapBeforeMark = 3` Ziffernhöhen vom `=` zum ersten Strich und weiter `gapInLine = 1.5` zwischen den Strichen
  (vorher überall 1,5: bei 253 von 767 `=` wurde gar nichts gesammelt, jetzt bei 75 von 811). Der zweite Balken eines
  `=` sitzt oft zur Seite geschoben: `barOverlap = 0.25` statt 0.55 (44 weitere Paare, von 15 angesehenen waren 14 ein
  `=`; römische Ziffern, Unterstreichungen und Bruchstriche bleiben draußen, weil sie weiter auseinander stehen).
  Bekannt: `⇒` beginnt mit zwei Balken und löst wie ein `=` aus, bevor die Spitze geschrieben ist.
- Brüche (aus Phase 3a vorgezogen, nur das Zusammenfassen, nicht das Lesen): Ein flacher Strich mit Schrift darüber
  **und** darunter ist ein Bruchstrich; Zähler und Nenner bis zwei Ziffernhöhen Abstand gehören zur Rechnung, auch
  Brüche in Brüchen. Ein Minus ohne Schrift darüber und darunter bleibt ein Minus. Die Antwort steht bei einem Bruch
  auf der Höhe des `=` und nicht auf dem Fuß des Zählers. Gefunden beim Test am iPad: Vorher zählte nur, was im Band
  der `=`-Zeile lag, also oft nur der Zähler.
- Ablauf: 0.3 s Geduld (jeder Stift-Kontakt bricht ab), Glow mit Halo und Lichtstreifen, drei pulsierende Punkte
  (mindestens 0.5 s), Antwort als `TextBox` in Handschrift-Font (`Noteworthy-Light`), Größe und Grundlinie aus der
  Schrift. Ein Undo entfernt `=` und Antwort. Antworten ohne Rechen-Striche werden entfernt.
- Korrektur: Finger-Tipp auf die Antwort (bei "Apple Pencil only", wie im Normalfall) oder Auswahl ▸ "Edit calculation".

**Bekannte Lücken, bewusst offen für Phase 2–4:**
- (Erledigt in Phase 2: Es gibt jetzt einen Erkenner, siehe unten.)
- Die Schriftgröße der Antwort nimmt das 75. Perzentil der Strichhöhen; ein hohes Pluszeichen kann sie nach oben
  ziehen. Mit echten Ziffern am Gerät nachjustieren (Median ohne Operatoren, sobald Zeichen bekannt sind).
- Wird die Rechnung nur verschoben oder teilweise überschrieben, bleibt die Antwort stehen oder wird entfernt; ein
  automatisches Neuberechnen gibt es erst in Phase 4.
- Ein Finger-Tipp auf die Antwort öffnet das Korrektur-Sheet nur bei "Apple Pencil only"; ist die Einstellung aus,
  malt der Finger stattdessen.
- Glow, Punkte und Zeiten sind nur im Simulator gesehen. Das Gefühl am iPad mit Pencil bewertest du.
- An echten Seiten gemessen (133 Seiten, 811 `=`, `RealPageAuditTests`): Nur etwa jede zehnte Zeile ist reine
  Arithmetik, der Rest ist Algebra mit Buchstaben, Wurzeln, Hochzahlen, `⇒` und Vektoren, also außerhalb des
  Alphabets. Von 736 gesammelten Zeilen bleibt in 522 mindestens ein Strich, den kein Zuschnitt als Zeichen nimmt
  (zusammen 1171 Striche, davon 483 breiter als 0,6 Ziffernhöhen). Nach Stichproben sind es überwiegend Buchstaben,
  kaum zwei Ziffern in einem Strich. Zwei Ziffernformen dieser Schrift kennt das vortrainierte Netz nicht:
  die **1 als „Λ“** (langer Aufstrich von links unten, dann senkrechter Abstrich; 73 von 73 angesehenen Strichen,
  das Netz gibt `1` höchstens 0,48 und weist sie meist ab) und die **5 mit flachem Dach und Haken**, die wie ein
  „h“ aussieht. Das ist die in der Schweiz und in Deutschland gelehrte Form. Eine Regel, die ein Λ als `1`
  nimmt, löste nur eine Handvoll Zeilen (verifiziert 2 → 2), weil die Zeilen sonst an Buchstaben scheitern.
  Das gehörte ins Training des Netzes, nicht in den Zuschnitt, und ist dort jetzt (siehe „Formen, die in diesen Daten fehlen“).

### Phase 2: Erkenner (geliefert), mit einer Abweichung vom Plan

**Entscheidung:** Statt sofort ein trainiertes Core-ML-Netz zu bauen, ist der erste Erkenner ein **Template-Erkenner**
in reinem Swift (`SymbolClassifier`): Ein Zeichen wird als Punktwolke mit den bekannten Formen verglichen, die
nächste gewinnt. Grund: Es gab keine Handschriftdaten, ein Netz hätte sich nicht sinnvoll trainieren lassen. Der
Template-Erkenner funktioniert schon mit wenigen Beispielen, wird mit **deinen** Proben sofort besser, ist im Test
messbar und braucht keine Python-Toolchain. `ExpressionRecognizing` bleibt gleich; ein Core-ML-Modell kann später
dahinter einziehen, falls der Benchmark an echter Schrift es verlangt.

Gebaut (Core, `Calculator/`):
- `Glyphs.swift`: Strichformen der Zeichen (`0–9 + − × ÷ ( )`) in mehreren Schreibweisen; `StockTemplates` macht
  daraus verformte Vorlagen (fest, immer dieselben). Das ist der Start, bevor es Proben gibt.
- `SymbolClassifier.swift`: Normalisierung (24 Punkte, Schwerpunkt, Größe), Chamfer-Abstand, frühes Abbrechen.
- `LineReader.swift`: Zerlegt die Striche in Symbole (Programmierung über aufeinanderfolgende Striche, bis vier),
  liest eine Zeile von links nach rechts mit Brüchen (Bruchstrich mit Schrift darüber und darunter), und nutzt die
  **Grammatik als Korrektiv**: Ein unklares Symbol behält seine Alternativen, ist nur eine davon eine Rechnung, gilt
  sie; sind es mehrere, ist die Lesung nicht sicher. Auch die Aufteilung der Striche gilt als Lesung: gibt es eine
  fast gleich gute andere Aufteilung mit anderem Ergebnis, ist das Ergebnis unsicher. Die Konfidenz ist die des
  unsichersten Symbols. Symbole, die sich in einer Zeile überlagern (eine `8` aus zwei Ringen als `00`, ein `+` als `-`
  und `1`), sind keine Zeile und werden nicht gelesen.
- `Corpus.swift`: Format der Proben (Zeichen und ganze Rechnungen), Vorlagen aus Zeichen-Proben, Trainings-Aufgaben.
- App: `CalculatorCorpusStore` (eine Datei in Application Support), `CalculatorTrainer` (Einstellungen ▸ Calculator
  pen ▸ "Teach your handwriting", im Vollbild), Korrekturen im Sheet werden als Rechnungs-Probe gemerkt.

**Gemessen (synthetisch, nicht an echter Schrift):** 900 zufällige Ausdrücke mit verbogenen Zeichen, drei Stärken der
Verformung: bei normaler Verformung 90 % richtig **und** sicher, bei starker 50 %, der Rest `?`, und **kein einziger
falscher Ausdruck wurde als sicher ausgegeben**. Genau diese Eigenschaft sichert der Benchmark: `swift test -c release
-Xswiftc -enable-testing --filter SymbolRecognition` mit `NOTECRAFT_RECOGNITION_BENCHMARK=1` (2 s). Die normale
Test-Suite führt eine kleine Stichprobe mit denselben zwei Zusagen aus. Eine Lesung dauert im optimierten Build etwa
9 ms. Die Verformung ist **mein** Modell von Handschrift; wie gut es echte Schrift trifft, zeigt erst dein Gegentest.

**Bewusste Einschränkungen:**
- Kein handgeschriebenes `/`: Es ist von einer schrägen `1` nicht zu trennen. Division wird mit `÷` oder Bruchstrich
  geschrieben (getippt im Korrektur-Sheet geht `/`). Der Punkt wird an seiner Größe erkannt, ein Komma gibt es nicht.
- Noch nicht gelesen: Hochgestelltes (Potenzen), `√`, `%`, Buchstaben (Variablen, Gleichungen), mehrzeilige Rechnungen.
  Die Rechen-Engine kennt Potenz, Wurzel und Prozent bereits; es fehlt das Lesen (Phase 3).
- Die Stock-Vorlagen kommen aus meinem Kopf, nicht aus Daten. Deine Proben haben Vorrang nur dadurch, dass sie
  näher liegen; ein Gewicht für eigene Proben gibt es noch nicht.
- Das Gewicht bei zwei fast gleichen Symbolen (`7`/`1`, `4`/`9`) kommt aus dem Rand zwischen Nummer eins und zwei; die
  Schwellen (`farthest`, `certainMargin`, `goodFit`) sind an synthetischen Daten eingestellt und an echter Schrift
  nachzustellen.

**Was ich von dir brauche, um die Schwellen an echte Schrift zu bringen:** im Trainer pro Zeichen 5 bis 10 Proben
schreiben (Symbole), danach 20 bis 30 Rechnungen (Rechnungen), und die Datei über "Share samples" schicken oder
ablegen. Daraus wird ein Benchmark an deiner Schrift, der die Schwellen festlegt.

### Phase 2b: vortrainiertes Modell (geliefert), wählbar neben der eigenen Schrift

Der Template-Erkenner liest auf echter Schrift schlecht, solange die eigenen Proben fehlen: Mit den Stock-Formen
allein sind nur **64 %** der Ziffern von Schreibern, die er nie gesehen hat, richtig. Deshalb gibt es ein zweites,
vortrainiertes Modell, das ohne Training funktioniert. Einstellungen ▸ Calculator pen wählt, womit der Stift liest
(`Preferences.calculatorRecognition`, Standard: vortrainiert):

| Wahl | Erkenner | Lernt aus |
| --- | --- | --- |
| Pretrained model | `PretrainedRecognizer` (`NeuralSymbolClassifier`) | öffentlichen Daten, siehe unten; deine Proben werden nicht gelesen |
| My handwriting | `TemplateRecognizer` (`SymbolClassifier`) | Stock-Formen und deine Proben aus dem Trainer |

Beide laufen durch denselben `LineReader` (Zerlegen in Symbole, Zeilenlayout, Grammatik, Konfidenz). Er fragt nur noch
ein `SymbolClassifying`: welche Symbole die Striche sein können, wie sicher das ist, was die Lesung kostet.

**Das Netz** (`SymbolNet.swift`, reines Swift, kein Core ML, damit es auf dem iPad und in `swift test` identisch läuft):
zwei 3×3-Faltungen mit Pooling, zwei Dense-Schichten, 106 000 Zahlen (212 KB als float16). Eingabe ist ein 28×28-Bild
der Striche eines Symbols, gebaut wie bei MNIST (`SymbolRaster.swift`: lange Seite auf 20 px, Schwerpunkt in die
Mitte, 2,2 px Strichbreite). Ausgabe sind 17 Wahrscheinlichkeiten: die 16 Symbole und **"kein Symbol"** (zwei Symbole
als eines geschnitten, Gekritzel, ein Schrägstrich). Diese Klasse ersetzt die feste Breitengrenze des Template-Lesers
(`widestGroup`) und lässt den Leser eine schlechte Zerlegung von einer guten unterscheiden. Eine Ziffer gilt als
sicher, wenn das Netz fast seine ganze Überzeugung auf sie legt (`NeuralSymbolClassifier.unsureGap`/`sureGap`);
"kein Symbol" zählt dabei als Rivale wie jedes andere Symbol.

**Woher die Zahlen kommen** (`scripts/symbols/train_symbols.py`, PyTorch, deterministisch für einen Seed, lädt nur
diese zwei Datensätze):
- **MNIST** (Y. LeCun et al., aus den NIST Special Databases 1 und 3): 60 000 Ziffernbilder. Es gibt keinen
  ausdrücklichen Lizenztext; im Modell stecken nur Gewichte, keine Bilder.
- **Pen-Based Recognition of Handwritten Digits** (E. Alpaydin, F. Alimoglu, UCI Machine Learning Repository,
  **CC BY 4.0**, Namensnennung): Ziffern von 44 Schreibern mit einem Stift auf einem Tablet, als Striche. Die 30
  Schreiber des Trainingsteils werden zum Training genutzt, die **14 anderen nie**.
- Operatoren (`+ - × ÷ ( )`) und die Klasse "kein Symbol" werden in dem Skript als Striche gezeichnet (Neigung,
  Streckung, Wellen, Zittern; Paare aus je zwei Symbolen, Gekritzel, Schrägstriche). Ein Minus darf bis etwa 20° kippen,
  ein Schrägstrich ist erst ab 30° einer: beide Bereiche dürfen sich im Training nicht überlappen (das war der erste
  Fehler: ein Minus wurde in der Hälfte der Fälle abgelehnt).
- **Formen, die in diesen Daten fehlen.** In der Schweiz und in Deutschland schreibt man die **1 als „Λ“** (Aufstrich von
  links unten zur Spitze, dann senkrechter Abstrich) und manche die **5 mit flachem Dach, das zuletzt kommt**. Das Netz
  kannte beides nicht (an echten Seiten: die „Λ“-Eins las es zu 27 % als 1, nur 3 % sicher; die 5 zu 3 %).
  Deshalb zeichnet das Skript mit `--european 0.05` selbst „Λ“-Einsen (`european_one`, 5 % der gezeichneten Ziffern) und
  mischt mit `--mine` echte Striche von diesen Seiten in den Ziffernvorrat (`goodnotes_labels.py`: 400 „Λ“-Einsen und
  101 5er, die eine Formregel findet, dazu was das alte Netz mit mindestens 0,97 als Ziffer las, höchstens 250 je Ziffer,
  damit nichts außer den zwei neuen Formen die Striche einer Hand verrät; sie sind per Hand angesehen, nicht beschriftet).
  Seiten, deren Nummer durch 4 teilbar ist, bleiben zurück und werden nie trainiert. Auf ihnen (123 „Λ“-Einsen, 37
  5er mit Dach): **„Λ“-Eins 27 % → 100 % richtig (sicher 3 % → 97 %), 5 mit Dach 3 % → 78 % (sicher 73 %)**; alle anderen
  Ziffern dieser Hand bleiben richtig. Der Preis: MNIST 97,56 → 97,36 %, Operatoren 99,9 → 99,8 %, zwei Symbole als
  eines geschnitten werden zu 96,8 statt 97,2 % abgelehnt, 0,46 statt 0,29 % echte Ziffern gelten als „kein Symbol“;
  Pendigits (neue Schreiber) 98,43 → 98,57 %. Falsch **und** sicher: 7 statt 4 von 3498 Ziffern, bei den 300 Rechnungen
  unverändert 4 (dieselben); das ist im Rauschen, aber nicht besser. Die neuen Tests (`SymbolNetTests`) lesen eine
  gebaute „Λ“-Eins und eine 5 mit Dach als sicher und fallen mit den alten Gewichten durch.
  Auf den Seiten selbst ändert das kaum etwas (bestätigte Rechnungen 2 → 2), weil fast alle Zeilen Algebra sind.
  Gewichte neu machen: `python3 scripts/symbols/train_symbols.py --data <dir> --mine <reader.json> --european 0.05`.
- `SymbolRaster` und `render` im Skript sind derselbe Algorithmus; `SymbolNetTests` vergleicht beide an festen Strichen.
  Ändert sich einer, muss der andere folgen und das Netz neu trainiert werden.

**Gemessen** (nicht trainierte Schreiber, echte Stiftstriche; `NOTECRAFT_PENDIGITS=<pendigits-orig.tes> swift test -c release
-Xswiftc -enable-testing --filter RealStroke`, die Datei ist `pendigits-orig.tes.Z` von archive.ics.uci.edu/dataset/81
mit `gzip -d` entpackt):

| | Vortrainiertes Modell | Stock-Formen |
| --- | --- | --- |
| einzelne Ziffern (3498 von 14 Schreibern) | **98,2 %** richtig, 1,2 % abgelehnt, 7 falsch und sicher | 63,8 % richtig |
| 300 Rechnungen aus diesen Ziffern und gezeichneten Operatoren | 238 richtig **und** sicher, 34 richtig aber unsicher (`?`), 5 falsch aber unsicher, 19 nicht gelesen, **4 falsch und sicher** | 0 richtig und sicher |

Die zwei falschen und sicheren Lesungen waren beide eine 9, die als 7 gelesen wurde. Das Netz ist bei etwa 0,1 % der
Ziffern sicher und falsch; das lässt sich mit Schwellen nicht wegbekommen (bei Konfidenz 0,9 bleiben 2 von 3498). Anders
als beim Template-Leser (kein einziger sicherer Fehler in 900 synthetischen Rechnungen) ist das hier gemessen und
nicht durch den Aufbau zugesichert; ein falsches Ergebnis lässt sich durch Tippen auf die Antwort korrigieren, und die
Korrektur wird als Probe gemerkt. Auf den verbogenen Stock-Glyphen (`SymbolRecognitionTests`, 300 Rechnungen je Stärke):
264 und 212 richtig und sicher, kein sicherer Fehler.

### Daten aus normalem Schreiben

Entschieden am 23. Dezember 2026: Niemand schreibt Proben auf Kommando. Trainiert wird mit dem, was beim normalen
Gebrauch der App entsteht. Ein Notizbuch speichert ohnehin jeden Strich in der Reihenfolge, in der er geschrieben
wurde; die App zeichnet dafür nichts zusätzlich auf, und auch alte Notizbücher zählen.

1. **Export** (Einstellungen ▸ Speicher ▸ Handschrift exportieren, `HandwritingExport.swift`): Man wählt Dokumente und
   bekommt eine ZIP-Datei mit den Wegen des Stifts (`HandwritingSamples`). Titel, getippter Text, Bilder, PDF-Seiten,
   Farben, Druck, Neigung und Kennungen sind nicht darin, wohl aber alles, was von Hand geschrieben ist: Die Datei
   ist so privat wie die Notizen und gehört nicht ins Repository.
2. **Schneiden:** `python3 -I scripts/symbols/notebook_strokes.py <export.zip> <dir>` macht daraus Seiten in einheitlicher
   Schriftgröße, `goodnotes_symbols.py <dir> <symbols.json>` schneidet sie in Kandidaten für einzelne Symbole.
3. **Raten:** `NOTECRAFT_SYMBOLS_IN=<symbols.json> NOTECRAFT_SYMBOLS_OUT=<pred.tsv> swift test -c release -Xswiftc
   -enable-testing --filter theNetworkReadsEachCutSymbol` lässt das Netz jeden Kandidaten lesen.
4. **Säubern:** `symbol_sheets.py make` malt Bögen mit je 80 gleich gelesenen Symbolen, das unsicherste zuerst, jedes mit
   seinen Nachbarn in Grau. Wer sie ansieht, schreibt auf, welche Bögen stimmen und welche Symbole falsch geraten
   sind; `symbol_sheets.py apply` macht daraus `reader.json`. Was auf keinem angesehenen Bogen steht, wird nicht benutzt.
5. **Trainieren:** `train_symbols.py --mine reader.json`. Neu lernt das Netz auch echte Operatoren und echte
   Nicht-Symbole (Teile von Wörtern) statt nur gezeichneter; jede vierte Seite bleibt zum Messen zurück.

Der ganze Weg lässt sich ohne fremde Notizen ausprobieren: `NOTECRAFT_SAMPLE_EXPORT=<datei.zip> swift test --filter
anExportOfMadeUpNotebooks` schreibt einen erfundenen Export und daneben, was jeder Strich bedeutet. Zeichen, für die das
Netz noch keine Klasse hat (`=`, `x`), lassen sich auf den Bögen schon beschriften und bleiben in `reader.json` stehen.

**Noch nicht gemessen:** Schrift auf dem iPad mit dem Pencil. Die Daten stammen von einem Tablet aus den 1990ern (100-ms-Takt)
und von Formularen von Angestellten und Schülern (NIST); Neigung, Tempo und Strichbreite des Pencils können abweichen. Auch Operatoren sind nur gezeichnet,
nicht von Menschen geschrieben. Wer Ziffern häufiger falsch gelesen bekommt, wählt "My handwriting" und schreibt Proben.

## 13. Risiken

- **Genauigkeit** bleibt das Hauptrisiko. Gegenmittel: Schicht 3–5 aus Abschnitt 6; Release nur über Benchmark.
- **Trainingsdaten:** Menge, Vielfalt der Schreiber und Lizenz. Eigener Korpus kostet Zeit, ist aber lizenzsauber.
- **Verwechslungspaare:** `1/7/l`, `5/S`, `0/o/.`, `-`/Bruchstrich, `÷`/`+`, `x` als Mal oder Variable, `,` vs. `.`.
- **Zuordnung:** Rechnungen dicht beieinander; durch Glow sichtbar, durch Popover korrigierbar.
- **Format-Kompatibilität** mit älteren App-Versionen (Abschnitt 2).
- **Mehrere Fenster / Split View:** Overlays und Engine-Zustand müssen pro Fenster/Größe funktionieren; siehe offene
  iPad-Punkte in `CLAUDE.md`.
- **Ältere iPads:** Latenz-Budget auf dem schwächsten unterstützten Gerät (iOS 17) prüfen.

## 14. Noch offen

1. Trainingsdaten kommen aus normalen Notizbüchern (Abschnitt „Daten aus normalem Schreiben“). Offen ist, wer außer dir
   einen Export beisteuert; eine einzige Hand reicht nicht für andere Schriften.
2. Soll die App kommerziell werden? Das entscheidet, ob Fremd-Datensätze je in Frage kommen.
3. Name und Symbol des Tools in der Toolbar.
4. Undo-Verhalten (Abschnitt 8) und Mindestzeit der Punkte nach dem ersten Test am iPad bestätigen.
5. Soll das Kreuz-`×` in v1 Pflicht sein (also Buchstaben-`x` nie als Mal akzeptiert)? Das würde die `x`-Mehrdeutigkeit
   ganz entfernen, kostet aber Komfort.
