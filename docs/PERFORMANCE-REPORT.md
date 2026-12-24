# Performance- und Qualitätsreport: Paperless für macOS

Stand: 22.12.2026 · Geprüft: `bench/baseline` (= `feat/full-app-catalina` + `feat/thumbs-settings-sidebar`) · Zielsystem: **ausschließlich macOS 10.15 Catalina, x86_64**

## 1. Ergebnis in Kürze

1. **Hauptursache für Trägheit ist ein einziger Mechanismus.** Jede Änderung im `AppState` löst `refreshAllUI()` aus. Das blendet alle Seiten aus und wieder ein und baut Sidebar, Kopfzeile, Filterleiste und die aktive Seite komplett neu. Ein Statuswechsel, an dem sich *nichts* ändert, blockiert den Main Thread im Raster **124 ms**, in der Liste **126 ms**. Für flüssige 60 Hz stehen 16,7 ms zur Verfügung.
2. **Derselbe Mechanismus verursacht Bugs.** Hintergrund-Updates nehmen Eingabefeldern den Fokus und löschen die Tastaturauswahl im Raster. Beides ist per Messlauf nachgewiesen.
3. **Es gibt einen Datenverlust-Fehler:** Wer während eines laufenden Speichervorgangs weitertippt, verliert diese Eingaben.
4. **Ladezeiten:** Beim Verbinden wartet die Oberfläche auf die langsamste von neun Antworten. Es gibt keinen lokalen Stand für den nächsten Start.

Ohne sichtbare Designänderung sind nach dieser Analyse bei den häufigsten Aktionen Verbesserungen um eine Größenordnung realistisch.

## 2. Methode und Grenzen

- **Codeprüfung** der Swift-Quellen, Schwerpunkt auf Zustandsverwaltung, Netzwerk, Caches, allen Seiten und dem PDF-Editor.
- **Messung** mit `PaperlessMac --benchmark <datei>` (Release-Build, 400 erfundene Dokumente, 80 Schlagwörter, 120 Korrespondenten, 25 Typen). Gemessen wird von der Aktion bis zum fertig gezeichneten Fenster; Median aus 5 Durchläufen. Ein Vergleich läuft bei jedem Push auf `bench/**`, Vorher und Nachher abwechselnd auf demselben Rechner.
- **Grenze 1:** Der CI-Rechner ist ein Apple-Silicon-Mac mit macOS 15 und führt einen ARM-Build aus. Absolute Zeiten gelten nicht für einen Catalina-Mac. Aussagekräftig ist der Vorher-Nachher-Vergleich. Auf älteren Intel-Macs ist mit längeren Zeiten zu rechnen.
- **Grenze 2:** Netzwerkzeiten hängen vom Server ab. N-Befunde stammen aus der Codeprüfung, nicht aus einer Messung.
- **Grenze 3:** Ein Lauf auf einem echten Catalina-Mac steht aus.

## 3. Messwerte (Ausgangslage) und Ziele

Ziele gelten auf demselben CI-Rechner.

„Vorher“ und „Nachher“ stammen aus demselben Vergleichslauf (51090585287, Commit `60c7edf`). Beide Versionen liefen abwechselnd auf demselben Rechner. Die Ausgangswerte weichen deshalb leicht von der ersten Messung ab, aus der die Ziele abgeleitet sind.

| Aktion | Vorher (ms) | Nachher (ms) | Ziel (ms) | Erreicht |
|---|---:|---:|---:|---|
| Statuswechsel ohne Änderung, Raster | 120,8 | 0,4 | ≤ 3 | ja |
| Statuswechsel ohne Änderung, Liste | 119,3 | 0,2 | ≤ 3 | ja |
| Statuswechsel ohne Änderung, Detail | 22,1 | 0,1 | ≤ 3 | ja |
| Dokument auswählen, Raster | 120,4 | 0,5 | ≤ 10 | ja |
| Dokument auswählen, Liste | 117,6 | 0,4 | ≤ 10 | ja |
| Raster ↔ Liste | 128,3 | 1,6 | ≤ 40 | ja |
| Dashboard ↔ Dokumente | 200,9 | 13,3 | ≤ 60 | ja |
| Studium-Kalender ↔ Dokumente | 194,3 | 4,3 | ≤ 80 | ja |
| Suchergebnis anzeigen | 201,6 | 38,4 | ≤ 60 | ja |
| Sidebar ein-/ausklappen | 134,6 | 13,0 | ≤ 40 | ja |
| Dokument öffnen | 89,3 | 28,7 | ≤ 45 | ja |
| Fenstergröße ändern, Raster | 22,1 | 16,3 | ≤ 14 | **nein**, siehe unten |
| Fenstergröße ändern, Detail | 20,2 | 11,8 | ≤ 14 | ja |
| Scrollen Raster, p95 je Bild | 15,5 | 5,9 | ≤ 8 | ja |
| Scrollen Liste, p95 je Bild | 9,1 | 5,4 | ≤ 8 | ja |
| Start: Fenster mit 400 Dokumenten | 609 | 145 | ≤ 250 | ja |

| Kennzahl | Vorher | Nachher | Ziel | Erreicht |
|---|---:|---:|---:|---|
| Views nach dem Start | 2174 | 444 | ≤ 1000 | ja |
| Speicherbedarf nach dem Durchlauf | 315 MB | 231 MB | ≤ 220 MB | **nicht sicher**, siehe Streuung |
| Fokus im Inspector übersteht ein Update | nein | ja | ja | ja |
| Tastaturauswahl im Raster übersteht ein Update | nein | ja | ja | ja |

**Fenstergröße ändern, Raster:** Die Rechenzeit fiel in den Vergleichsläufen von rund 19 auf 5–6 ms. Der Rest ist Warten auf den nächsten Bildtakt (16,7 ms bei 60 Hz). Ein Stack-Profil zeigt die Stelle: Ändert sich die Kartenbreite, ändert sich bei gekürzten Titeln der sichtbare Text. `NSTextLayer` zeichnet ihn neu und wartet in `CABackingStoreSynchronize`, bis der Fensterserver den alten Puffer freigibt. In den Messdaten sind alle Titel gekürzt. Titel, die in die Karte passen, werden nicht mehr neu gezeichnet. Umgehen ließe sich das Warten nur mit selbst gerenderten Textbildern; das würde die Textdarstellung ändern, ohne dass mehr Bilder auf dem Schirm ankämen.

**Anteil der Demo-Daten:** Ein Teil des Gewinns bei Suche, Dashboard und Start stammt aus schnelleren Demo-Daten und fällt mit einem echten Server nicht an. `DemoData.swift` durchsucht Texte jetzt byteweise, liest Sortierwerte nur einmal je Dokument und merkt sich die Statistik. Diese Arbeit erledigt sonst der Server. `DemoPDFGenerator.swift` behält nur noch 24 erzeugte PDFs, das senkt einen Teil des gemessenen Speicherbedarfs. Wie groß diese Anteile sind, wurde nicht einzeln gemessen. Statuswechsel, Auswahl, Scrollen, Sidebar und Fenstergröße hängen nicht davon ab.

**Streuung:** Die CI-Rechner sind unterschiedlich schnell. Über die Läufe lag das Raster-Scrollen (p95) zwischen 4,5 und 8,7 ms, das Listen-Scrollen zwischen 4,0 und 7,8 ms, der Speicherbedarf zwischen 188 und 263 MB. Der höchste Speicherwert entstand vor der letzten Änderung am Vorschau-Cache. Seitdem pendeln die einzelnen Runden zwischen 188 und 249 MB (Lauf 51086474279: 193–245, Median 206; Lauf 51090585287: 188–249, Median 231). Der Bereich ist in beiden Läufen gleich, das Ziel von 220 MB wird aber nicht in jeder Runde erreicht.

## 4. Befunde: Performance der Oberfläche

| ID | Prio | Befund | Ort | Maßnahme | Status |
|---|---|---|---|---|---|
| P1 | kritisch | Jede Änderung aktualisiert alles; alle Seiten werden aus- und eingeblendet | `MainWindowController.refreshAllUI` (434), `AppState.notifyChange` (3022) | Änderungen nach Bereich melden (`OptionSet`), pro Runloop zusammenfassen, Sichtbarkeit nur bei echtem Seitenwechsel ändern | umgesetzt |
| P2 | hoch | Alle Seiten samt Views entstehen beim Start | `MainWindowController.init`, `pageViews` | Seiten erst beim ersten Öffnen erzeugen | umgesetzt |
| P3 | kritisch | Filterleiste baut alle Typ- und Korrespondenten-Pillen bei jedem Update neu; ebenso Filterpanel, Verwaltungs-Pillen, Upload- und Versions-Popover | `FilterBarView.refresh` (228), `AdvancedFilterPanelView`, `ManagementViewController` | Nur bei geänderten Daten neu bauen, sonst Zustand der vorhandenen Pillen setzen; doppelte Auslöser entfernen | umgesetzt |
| P4 | kritisch | Raster lädt bei jedem Update komplett neu, bei Studium-Updates zweimal | `DocumentGridViewController` (105, 150) | Inhalt vergleichen; Auswahl und Badges an sichtbaren Zellen ändern, neue Seiten einfügen | umgesetzt |
| P5 | hoch | Karten: Schatten ohne `shadowPath`, Farben und Tag-Punkte ständig neu, Bild per CPU in `draw(_:)` | `DocumentGridViewController` (540–650, 751) | `shadowPath`, Farb-Cache, Bild als Layer-Inhalt, kein Leeren bei gleichem Bild | umgesetzt |
| P6 | kritisch | Liste lädt bei jedem Update neu; Auswahlwechsel durchläuft alle Zeilen | `DocumentListViewController` (97, 112, 169) | Wie P4; Auswahl über Dokument-ID statt Zeilennummer | umgesetzt |
| P7 | hoch | Sidebar lädt bei jedem Update neu, Zellen werden nicht wiederverwendet | `SidebarViewController` (91–95) | Nur geänderte Zeilen/Zähler, Zellen wiederverwenden | umgesetzt |
| P8 | mittel | Icons werden bei jedem Aufruf neu erzeugt | `VectorIcons.icon` | Cache nach Name, Größe, Template | umgesetzt |
| P9 | mittel | Setter melden Änderungen, auch wenn der Wert gleich bleibt | `AppState` (`displayMode`, `isSidebarCollapsed`, `isInspectorOpen`, `isAdvancedFilterOpen`, Glas) | Gleichheit prüfen | umgesetzt |
| P10 | hoch | Detail: Farben bei jedem Layout-Durchgang; 5 Menüs bei jedem Update neu; PDF, Bild und Text auf dem Main Thread geladen; Textvergleich des ganzen OCR-Inhalts pro Tastendruck; etwa 7 Anfragen pro Öffnen, auch für verdeckte Tabs | `DocumentDetailViewController` (319, 350, 409, 1429) | Farben nur bei Erscheinungswechsel, Menüs nur bei Datenänderung, Laden im Hintergrund, Dirty-Flag, Tabs erst bei Bedarf laden | umgesetzt |
| P11 | mittel | Seitenleiste, Inspector, Toast, Auswahlleiste und Filterpanel springen | diverse | Kurze Übergänge (0,15–0,2 s), „Bewegung reduzieren“ beachten | umgesetzt |
| P12 | mittel | Datumswerte werden für jede Zelle und jede Gruppierung neu geparst | `DocumentGrouper`, Zellen | Ergebnis je Zeichenkette cachen; nur neue Seiten gruppieren | umgesetzt |
| P13 | mittel | Kalender baut bei jedem Klick auf einen Termin das ganze Raster neu | `StudiumCalendarViewController` (`selectEvent`, `rebuildCalendarGrid`) | Nur Auswahl alter und neuer Karte ändern | umgesetzt |
| P14 | mittel | PDF-Editor kopiert das Dokument und rendert Vorschauen auf dem Main Thread; Vorschau-Schlüssel über Objektadresse kann nach dem Löschen einer Seite das falsche Bild liefern | `PDFPageEditorSheetController` | Vorschauen im Hintergrund, Schlüssel an die Seite binden, Speichern im Hintergrund erzeugen | umgesetzt |

## 5. Befunde: Netzwerk, Daten, Cache

| ID | Prio | Befund | Maßnahme | Status |
|---|---|---|---|---|
| N1 | kritisch | `loadInitialServerData` (910) zeigt Daten erst, wenn alle 9 Anfragen fertig sind; Kaltstart immer leer | Jede Antwort sofort anwenden; letzten Stand je Server lokal zwischenspeichern (nur für den Benutzer lesbar, beim Abmelden löschen) und im Hintergrund auffrischen | umgesetzt |
| N2 | hoch | Vorschaubilder teilen sich die 6 Verbindungen mit der API, ohne Begrenzung, Zusammenfassung oder Merker für Fehlschläge; Festplatten-Cache unbegrenzt, Schlüssel ohne Server | Eigene Session mit niedriger Priorität, Bündelung, kurzer Fehlschlag-Cache, Größenlimit, Server im Schlüssel | umgesetzt |
| N3 | hoch | `URLSession` schreibt private Antworten in den Standard-`URLCache`; sie überleben die Abmeldung | `urlCache = nil`, vorhandenen Cache einmalig leeren | umgesetzt |
| N4 | mittel | Eine serielle Rückruf-Queue für alle JSON-Dekodierungen | Dekodieren auf paralleler Queue | umgesetzt |
| N5 | hoch | PDF-Cache: doppelte Downloads bei Klick und Doppelklick, jeder Pfeiltastendruck lädt ein ganzes PDF, Aufräumen synchron beim Start | Laufende Downloads bündeln, Vorabladen verzögern, Aufräumen im Hintergrund | umgesetzt |
| N6 | hoch | Nach jedem Speichern oder Bulk-Vorgang springt die Liste auf Seite 1; Scrollposition und Vor/Zurück gehen verloren | Geändertes Dokument im Bestand ersetzen; Neuladen behält Umfang und Position | umgesetzt |
| N7 | mittel | Studium-Badges werden für alle geladenen Dokumente erneut geholt; Studium-Seiten laden doppelt | Nur neue IDs; Datenversion nur bei Änderung erhöhen | umgesetzt |
| N8 | mittel | `refreshTasks`, `refreshVersionInbox`, `serverTasksDidFinish` lösen Kaskaden voller Updates aus | Mit P1 zusammenfassen | umgesetzt |
| N9 | mittel | Jede Suche startet drei Anfragen, alte werden nicht abgebrochen | Abbrechen, Vorschläge nur bei offenem Popover | umgesetzt |
| N10 | hoch | Uploads lesen alle Dateien gleichzeitig in den Speicher, ohne Limit (`uploadFiles`, 1197) | Höchstens 2 parallel, Upload aus Datei | umgesetzt |
| N11 | niedrig | Dashboard lädt 40 Dokumente, zeigt 6 | Kleine Seite laden | umgesetzt |

## 6. Fehler

| ID | Schwere | Fehler | Status |
|---|---|---|---|
| B2 | **Datenverlust** | Eingaben während eines laufenden Speicherns werden überschrieben (`DocumentDetailViewController` 2667) | behoben, Test |
| B3 | hoch | Hintergrund-Update nimmt Inspector-Feldern den Fokus; Menüs ändern sich, während sie offen sind | behoben, Messlauf |
| B19 | hoch | Hintergrund-Update löscht die Tastaturauswahl im Raster | behoben, Messlauf |
| B4 | hoch | Nach Serverwechsel oder Abmeldung können verspätete Antworten des alten Kontos erscheinen (Aufgaben, Papierkorb, Versionen, Badges, Taxonomien, Ansichten) | behoben, Test |
| B6 | hoch | Datei-Drag: Zeitüberschreitung nach 90 s wird als Erfolg gemeldet; Zugriff auf Zustand außerhalb des Main Threads | behoben |
| B10 | hoch | Auswahl behält nach Filterwechsel unsichtbare Dokumente; Bulk-Aktion trifft sie | behoben, Test |
| B5 | mittel | Fehler beim Nachladen führt am Listenende zu Dauer-Wiederholungen | behoben, Test |
| B7 | mittel | Liste ohne Leer-, Offline- und Fehlerzustand; Raster zeigt bei Ladefehler „Keine Dokumente gefunden“ | behoben |
| B8 | mittel | Löschen der geöffneten Ansicht wechselt das Ziel, lädt aber keine Dokumente (2180) | behoben |
| B9 | mittel | Studium-Zuordnung mit Umbenennung aktualisiert Titel in Liste und Detail nicht (nur im Demo-Modus) | behoben |
| B11 | mittel | Papierkorb auf 100, Aufgaben auf 50 begrenzt, ohne Hinweis; Liste nach Wiederherstellen veraltet | behoben |
| B12 | mittel | Suche: Text bleibt beim Seitenwechsel stehen; Löschen über „x“ und Esc zurücksetzen | bestätigt und behoben: Das Suchfeld folgt der Seite, auch wenn es den Fokus hat; „x“ und Esc setzen zurück |
| B13 | mittel | Doppelklick im Auswahlmodus schaltet mehrfach um | behoben |
| B14 | mittel | Beim Zielwechsel bleiben alte Dokumente stehen, bis die neue Liste da ist | behoben |
| B17 | niedrig | Bulk-Drehen aktualisiert Vorschaubilder erst spät | behoben |
| B15 | niedrig | Menüpunkte sind aktiv, obwohl sie nichts tun können; Info-Text nennt „und neuer“ | behoben |
| B16 | niedrig | Toter Code für macOS 11 (`RedesignTheme` 116, `SidebarViewController` 172) | behoben |

B1 (Vorschaubilder im WebP-Format auf Catalina nicht darstellbar) ist auf dem geprüften Stand bereits behoben.

## 7. Rahmenbedingungen für die Umsetzung

- Nur APIs, die es in macOS 10.15 gibt. Kein `#available(macOS 11…)`, kein Swift Concurrency, keine SF Symbols. Die CI soll das prüfen.
- Aussehen bleibt gleich: gleiche Maße, Farben, Texte. Die Demo-Screenshots müssen bis auf beabsichtigte Fehlerkorrekturen übereinstimmen.
- `BenchmarkRunner.swift` und die Messlogik bleiben unverändert, sonst ist der Vergleich wertlos. Arbeit darf nicht per Timer aus dem Messfenster geschoben werden.

## 8. Abnahme

1. Zielwerte aus Abschnitt 3 im Vergleichslauf erreicht oder die Abweichung begründet; keine Kennzahl schlechter als vorher.
2. Beide Verhaltensprüfungen bestanden.
3. Alle Fehler aus Abschnitt 6 behoben, mit Tests, wo es ohne UI möglich ist.
4. CI grün, Screenshots verglichen.
5. Unabhängige Nachprüfung; Wiederholung, bis kein relevanter Befund übrig ist.

## 9. Stand der Umsetzung

Branch `feat/performance-catalina`, Code-Stand `60c7edf`. CI-Lauf 51090575978 grün (94 Tests), Benchmark-Lauf 51090585287. Bei Suche, Dashboard und Start enthält der Gewinn einen Anteil aus den Demo-Daten (siehe Abschnitt 3).

**Nachprüfung, Runde 1**

| Nr. | Befund | Umsetzung | Status |
|---|---|---|---|
| 1 | Der PDF-Cache konnte Dateien löschen, die gerade geladen, angezeigt oder kopiert wurden | Jeder Treffer frischt das Nutzungsdatum auf. Dateien, die laden, im Viewer offen sind oder in den letzten 10 Minuten benutzt wurden, bleiben auch über dem Limit. Export, Ziehen und „Im Finder“ laden eine fehlende Datei neu | umgesetzt, Cache-Regeln mit Tests; das Neuladen im Viewer ist nur im Code geprüft |
| 2 | Leere Ordner blieben im DragCache liegen | Der Cache entfernt ganze Dokument-Ordner und räumt leere mit auf. Ordner mit laufendem Download bleiben | umgesetzt, mit Test |
| 3 | Breite klassische Scrollbalken bei angeschlossener Maus | `OverlayScrollView` in eigener Datei, überall statt `NSScrollView`. Der Beobachter nur für die klassischen Balken ist entfernt | umgesetzt |
| 4 | Studium-Seiten leerten sich bei Ladefehlern | Was nicht lädt, behält den letzten Stand. Bei Anmeldung, Abmeldung und Demowechsel leeren sich alle vier Studium-Seiten sofort, auch verdeckte | umgesetzt, nur im Code geprüft |

**Neue Prüfungen in der CI**

- `scripts/check_catalina.py` meldet APIs ab macOS 11, Swift Concurrency und SF Symbols.
- Der Demo-Lauf löscht erfundene Dokumente, leert dabei eine ganze Gruppe und stellt alles wieder her. Raster und Liste müssen danach genau den Datenbestand zeigen.
- Unit-Tests für Änderungsvergleich, Bündelung, Cache-Schlüssel und -Limits, Sitzungswechsel, Speichern während weiterer Eingaben, Auswahl nach Filterwechsel und PDF-Seitenreihenfolge.

**Screenshots**

Verglichen wurden alle 16 Demo-Bilder mit Lauf 51065995856 (`feat/thumbs-settings-sidebar`, `6082f27`), die neuen stammen aus Lauf 51090575978.

- Sidebar: Der Inhalt sitzt in der CI 10 px tiefer, sonst ist er pixelgleich. Ab macOS 11 gibt das System Tabellen einen eigenen Rand; der Zweig, der ihn aufhob, war der tote Code aus B16. Unter Catalina gibt es diesen Rand nicht.
- Alles außerhalb der Sidebar: 7 Bilder sind gleich, eines davon mit 12 abweichenden Pixeln an runden Ecken.
- Die übrigen 9 Bilder (Dashboard, Raster, Liste, Detail, Kalender) zeigen statt des breiten klassischen Balkens den schmalen, der sich in Ruhe ausblendet. Der Inhalt nutzt den frei gewordenen Platz, Karten und Zeilen sind deshalb etwas breiter. Die Spaltenzahl im Raster ist gleich. Der Scrollbalken im PDF-Bereich gehört der `PDFView` des Systems und blieb unverändert.

**Nicht geprüft**

- Lauf auf einem echten Mac mit Catalina.
- Betrieb gegen einen echten Server; Netzwerkverhalten ist nur über Unit-Tests mit erfundenen Antworten abgesichert.
- Die Animationen (P11) sind im Code geprüft, aber nicht im Bewegtbild angesehen.

## 10. Nachprüfung nach dem UI-Umbau

Branch `feat/performance-nach-ui`, ausgehend von `feat/ui-modernisierung` (`304a22d`).

**Stand: auf einem Mac gebaut, getestet und nachgemessen** (CI-Lauf 51572886805 mit 383 Tests, Editor-Benchmark 51572902764, UI-Benchmark 51572902658, alle auf `1e18226`). Der Lauf auf einem echten Catalina-Mac steht weiter aus.

**Messung:** `PaperlessMac --benchmark-editor <datei>` (`WorkflowBenchmark.swift`, Workflow `editor-benchmark.yml`) misst, was der UI-Benchmark auslässt: den PDF-Editor mit einer erfundenen Datei von 300 Seiten und die Seite „Probleme“ mit 100 Karten gegen einen erfundenen Server auf demselben Rechner. Der Workflow baut den Stand vor den Änderungen (`1966a4e`) und den neuen und lässt beide abwechselnd laufen.

**Werte** aus Lauf 51572902764, beide Stände abwechselnd auf demselben Rechner, Median aus 3 Runden.

| Messung | Vorher | Nachher |
|---|---:|---:|
| Ergebnis einer schnell getippten Suche (10 Buchstaben) | 257 ms | 102 ms |
| Dieselbe Suche, Rechenzeit des Prozesses | 1013 ms | 782 ms |
| Zweite Suche mit 9000 Treffern, direkt danach | 86 ms | 224 ms, davon 150 ms Eingabepause |
| Scrollen mit 9000 Treffern, p95 je Schritt | 7,8 ms | 3,1 ms |
| Freihandstrich, 500 Punkte / 2000 Punkte | 56 / 731 ms | 24 / 101 ms |
| Klick auf eine Karte in „Probleme“, Rechenzeit des Main Threads | 432 ms | 28 ms |
| Klick auf eine Karte, GET-Anfragen (davon `problems/` ohne Filter) | 16 (3) | 7 (1) |
| Aktion in „Termine“ / „Kalender“ / „Einstellungen“, GET-Anfragen | 4 / 3 / 8 | 4 / 3 / 5 |
| Tastaturfokus bleibt nach dem Klick auf eine andere Karte | nein | ja |
| Vorschauen nach dem Neuladen der Seitenliste vollständig | nein | ja |
| Speicher im Bearbeitungsmodus (Lauf 51567399119) | 191 MB | 161 MB |

Das geschlossene Fenster wird in beiden Ständen freigegeben; die frühere Auffälligkeit lag an der Messung.

**Suche:** Zwei Zwischenstände waren langsamer als vorher. Die abbrechbare Suche von PDFKit (`beginFindString`) braucht für 300 Seiten rund 0,8 s, `findString` nur etwa 0,05 s. Und beim ersten Mal liest PDFKit den Text aller Seiten; das darf nicht erst nach der Eingabepause beginnen. `PDFTextSearch` sucht deshalb mit `findString` im Hintergrund und beginnt beim ersten Buchstaben. Es läuft immer nur eine Suche, überholte beginnen gar nicht erst, und vor einer Änderung an den Seiten wartet die App das Ende der laufenden ab.

| Punkt | Umsetzung | Status |
|---|---|---|
| 1 PDF-Suche | Der erste Buchstabe sucht sofort, weitere nach 0,15 s Eingabepause, immer im Hintergrund (`PDFTextSearch`). Jede Änderung am Dokument, Dokumentwechsel, Leeren und Schließen verwirft sie. Ab 200 Treffern werden nur die Treffer rund um die sichtbaren Seiten markiert; Anzahl und Springen umfassen weiter alle. Return in der Pause startet die Suche sofort | umgesetzt, gemessen |
| 2 Studium lädt doppelt | Eine Änderung erhöht die Datenversion sofort, die sichtbare Seite lädt dadurch genau einmal. Seite und Zähler teilen sich die Anfragen (`SharedLoad`). Antworten von vor einer Änderung werden verworfen und neu angefragt | umgesetzt, gemessen, Unit-Tests bestanden |
| 3 Karten in „Probleme“ | Nur Karten mit anderem Inhalt entstehen neu (`KeyedRowPlan`). Eine laufende Aktion sperrt nur die Knöpfe ihrer Karte. Der Fokus geht auf die Ersatzkarte über | umgesetzt, gemessen, Unit-Tests bestanden |
| 4 Freihand-Vorschau | Die Linie wächst um den neuen Punkt; neu aufgebaut wird sie nur nach Scrollen, Zoomen oder Drehen | umgesetzt, gemessen |
| 5 Vorschauzellen | Eine laufende Vorschau gehört der Zelle, die sie zuletzt verlangt hat; nur deren Ende bricht sie ab | umgesetzt, gemessen |
| M1 `updateViewer` | Hinzufügen und Rückgängig einer Anmerkung kosten zusammen mit dem Zeichnen 2,2 und 1,2 ms | ausgelassen, unter 5 ms |
| M2 `makeDocument` | Verschieben kostet 7,0 ms, Rückgängig 6,0 ms. Drehen braucht ohne Kopieren der Seiten schon 4,7 ms; für das Kopieren bleiben etwa 2 ms | ausgelassen, unter 5 ms und Risiko für Anmerkungen |
| M3 Speicher | Die geöffnete Datei wird eingeblendet statt ganz gelesen (`.mappedIfSafe`). Die App ersetzt Dateien nur, sie überschreibt sie nie. Die Daten nach dem Sichern bleiben: Das angezeigte Dokument benutzt dieselben | Teil 1 umgesetzt; beim Lesen kein messbarer Unterschied; Teil 2 ausgelassen |
| M4 Scrollen, Textmarker | Mausprüfung im Raster 0,1 ms je Scrollschritt, Textmarker 0,4 ms je Mausereignis. Liste und Startseite wurden nicht einzeln gemessen, prüfen aber auf dieselbe Weise | ausgelassen, unter 5 ms |

Dabei behoben: Eine Studium-Seite, die offen war, bevor die API-Stufe des Servers feststand, lud ausgeblendete Hinweise und manuelle Zuordnungen nicht nach. ⌘R lud an einem echten Server die offene Studium-Seite nicht sicher neu.

**UI-Benchmark** (Lauf 51572902658, v1.0.0 gegen `1e18226` mit Glas-Design, Median aus 5 Runden):

| Aktion | v1.0.0 | Neu |
|---|---:|---:|
| Sidebar ein-/ausklappen | 26,4 ms | 19,7 ms |
| Fenstergröße ändern, Detail / Raster | 13,9 / 12,2 ms | 10,8 / 10,8 ms |
| Dokument öffnen | 47,1 ms | 43,9 ms |
| Raster ↔ Liste | 5,4 ms | 5,9 ms |
| Dashboard ↔ Dokumente | 9,7 ms | 10,9 ms |
| Scrollen Liste, p95 | 28,0 ms | 21,6 ms |
| Scrollen Raster, p95 | 22,7 ms | 25,0 ms |
| Start bis zum ersten Bild | 493 ms | 485 ms |
| Speicherbedarf nach dem Durchlauf | 219 MB | 209 MB |

Über drei Läufe (51567399164, 51570532235, 51572902658) wechseln „Dokument öffnen“, Start, Seitenwechsel und Scrollen im Raster das Vorzeichen: Das ist Rauschen, das Glas-Design kostet dort nichts Messbares. In allen drei Läufen schneller ist das Ein- und Ausklappen der Sidebar. Die Rechner waren deutlich langsamer als der aus Abschnitt 3; die absoluten Werte sind nicht vergleichbar.

**Offen:** der Lauf auf einem echten Catalina-Mac.

## 11. Reihenfolge beim Laden und Vorschaubilder

**Stand: umgesetzt, auf einem Mac gebaut und getestet (Lauf 51572886805).** Ladezeiten hängen vom Server ab und sind hier nicht beziffert.

| ID | Prio | Befund | Umsetzung | Status |
|---|---|---|---|---|
| N12 | hoch | Start und Aktualisieren schickten rund 17 Anfragen gleichzeitig, die Dokumentliste teilte sich den Server mit allen | `LoadSteps` lädt in drei Schritten: die offene Seite; Stammdaten, Ansichten, Einstellungen und Zähler; zuletzt Versions-Eingang und Studium. Ein Schritt beginnt, wenn der vorige beantwortet ist, auch mit einem Fehler, spätestens nach 3 Sekunden. Es fällt also keine Anfrage aus | umgesetzt, Ablauf mit Tests |
| N13 | hoch | Listen luden zu jedem Dokument Volltext, eigene Felder und Notizen mit, die nur das vollständige Dokument zeigt | Listen, Versions-Eingang und Terminvorschläge nennen ihre Felder (`fields=`, siehe `DocumentFields`) | umgesetzt, mit Tests |
| N14 | hoch | Beim Öffnen eines Dokuments liefen Details, Vorschläge, Metadaten und Termin neben dem PDF | Die Datei zuerst; der Rest beginnt mit den ersten Bytes ihrer Antwort, bei einem Fehler sofort, spätestens nach 1 Sekunde. Eine Datei aus dem Cache hält nichts auf | umgesetzt, Beginn der Antwort mit Tests |
| N15 | niedrig | Server und Proxy konnten PDFs und Bilder für den Weg noch einmal komprimieren | Dateien und Vorschaubilder werden mit `Accept-Encoding: identity` geholt | umgesetzt, mit Test |
| N16 | mittel | Bis das PDF da war, stand im Viewer nur Text | Das Vorschaubild der ersten Seite steht so lange an ihrer Stelle und blendet dann aus. Es kommt nur aus dem Cache, kostet also keine Anfrage. Ältere Versionen und Originale zeigen es nicht, sie können anders aussehen | umgesetzt, Lage mit Tests |
| N17 | niedrig | Die Aufgabenliste wurde für das Dashboard geladen, das sie nicht zeigt, aber nicht für das offene Upload-Fenster | Geladen wird sie nur auf der Aufgabenseite und bei offenem Upload-Fenster, das Dashboard holt nur die Anzahl | umgesetzt, nur im Code geprüft |
| N18 | mittel | Jedes Vorschaubild wurde bei jedem Laden neu aus WebP dekodiert | Der Festplatten-Cache behält verkleinerte JPEGs. Bilder mit durchsichtigen Stellen bleiben, wie der Server sie schickt. Vorhandene Dateien werden weiter gelesen und beim ersten Lesen ersetzt; das Limit gilt wie bisher für den ganzen Ordner | umgesetzt, Dateinamen und Deckkraft mit Tests |
| N19 | mittel | Kartenbilder waren höchstens 360 Pixel groß und auf Retina-Bildschirmen unscharf | 720 Pixel bei doppelter Auflösung; mehr als etwa 500 × 707 liefert der Server nicht. Auf einem anderen Bildschirm laden Karten und Seitenleiste des Viewers ihre Bilder neu. Bei einfacher Auflösung bleibt es bei 360 | umgesetzt, Größen mit Tests |
| N20 | mittel | Die Zahl der Verbindungen begrenzt über HTTP/2 nichts, weil eine Verbindung beliebig viele Anfragen trägt | Höchstens 4 Vorschaubilder gleichzeitig (`JobLimiter`) | umgesetzt, `JobLimiter` mit Tests |

**Unbekannt ist nicht leer.** Was eine Liste nicht mitliefert, ist im Dokument `nil`:

- Der Inspektor schreibt, dass eigene Felder und Text noch laden, und bietet nach einem Fehler einen neuen Versuch an. Solange ein Wert unbekannt ist, lässt er sich nicht ändern, und eine Speicherung lässt ihn weg.
- Ob ein Dokument zu einem Filter nach Text oder eigenen Feldern passt, entscheidet der Server neu.

**Speicher der Vorschaubilder:** Das Limit bleibt bei 30 MB. Es reicht für etwa 80 Karten bei einfacher und 20 bei doppelter Auflösung. Sichtbare Karten halten ihr Bild selbst, die übrigen kommen als JPEG von der Festplatte zurück.

**Nur auf einem Mac prüfbar**

- Ob der Platzhalter genau auf der Seite liegt, die PDFKit zeichnet, und ob beim Ausblenden nichts blitzt.
- Schärfe und Nachladen beim Wechsel zwischen einem Bildschirm mit einfacher und einem mit doppelter Auflösung.
- Ladezeiten und Reihenfolge an einem echten Server.
