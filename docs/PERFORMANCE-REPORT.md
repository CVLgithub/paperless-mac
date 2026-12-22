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

| Aktion | Median (ms) | p95 (ms) | Ziel Median (ms) |
|---|---:|---:|---:|
| Statuswechsel ohne Änderung, Raster | 124 | 138 | ≤ 3 |
| Statuswechsel ohne Änderung, Liste | 126 | 136 | ≤ 3 |
| Statuswechsel ohne Änderung, Detail | 21 | 24 | ≤ 3 |
| Dokument auswählen, Raster | 120 | 128 | ≤ 10 |
| Dokument auswählen, Liste | 129 | 141 | ≤ 10 |
| Raster ↔ Liste | 123 | 136 | ≤ 40 |
| Dashboard ↔ Dokumente | 207 | 326 | ≤ 60 |
| Studium-Kalender ↔ Dokumente | 198 | 270 | ≤ 80 |
| Suchergebnis anzeigen | 206 | 217 | ≤ 60 |
| Sidebar ein-/ausklappen | 128 | 137 | ≤ 40 |
| Dokument öffnen | 79 | 128 | ≤ 45 |
| Fenstergröße ändern, Raster | 19 | 29 | ≤ 14 |
| Fenstergröße ändern, Detail | 19 | 21 | ≤ 14 |
| Scrollen Raster, je Bild | 4,4 | 17 | p95 ≤ 8 |
| Scrollen Liste, je Bild | 7,9 | 11 | p95 ≤ 8 |
| Start: Fenster mit 400 Dokumenten | 580 | – | ≤ 250 |

| Kennzahl | Wert | Ziel |
|---|---:|---:|
| Views nach dem Start | 2174 | ≤ 1000 |
| Speicherbedarf nach dem Durchlauf | 315 MB | ≤ 220 MB |
| Fokus im Inspector übersteht ein Update | **nicht bestanden** | bestanden |
| Tastaturauswahl im Raster übersteht ein Update | **nicht bestanden** | bestanden |

## 4. Befunde: Performance der Oberfläche

| ID | Prio | Befund | Ort | Maßnahme |
|---|---|---|---|---|
| P1 | kritisch | Jede Änderung aktualisiert alles; alle Seiten werden aus- und eingeblendet | `MainWindowController.refreshAllUI` (434), `AppState.notifyChange` (3022) | Änderungen nach Bereich melden (`OptionSet`), pro Runloop zusammenfassen, Sichtbarkeit nur bei echtem Seitenwechsel ändern |
| P2 | hoch | Alle Seiten samt Views entstehen beim Start | `MainWindowController.init`, `pageViews` | Seiten erst beim ersten Öffnen erzeugen |
| P3 | kritisch | Filterleiste baut alle Typ- und Korrespondenten-Pillen bei jedem Update neu; ebenso Filterpanel, Verwaltungs-Pillen, Upload- und Versions-Popover | `FilterBarView.refresh` (228), `AdvancedFilterPanelView`, `ManagementViewController` | Nur bei geänderten Daten neu bauen, sonst Zustand der vorhandenen Pillen setzen; doppelte Auslöser entfernen |
| P4 | kritisch | Raster lädt bei jedem Update komplett neu, bei Studium-Updates zweimal | `DocumentGridViewController` (105, 150) | Inhalt vergleichen; Auswahl und Badges an sichtbaren Zellen ändern, neue Seiten einfügen |
| P5 | hoch | Karten: Schatten ohne `shadowPath`, Farben und Tag-Punkte ständig neu, Bild per CPU in `draw(_:)` | `DocumentGridViewController` (540–650, 751) | `shadowPath`, Farb-Cache, Bild als Layer-Inhalt, kein Leeren bei gleichem Bild |
| P6 | kritisch | Liste lädt bei jedem Update neu; Auswahlwechsel durchläuft alle Zeilen | `DocumentListViewController` (97, 112, 169) | Wie P4; Auswahl über Dokument-ID statt Zeilennummer |
| P7 | hoch | Sidebar lädt bei jedem Update neu, Zellen werden nicht wiederverwendet | `SidebarViewController` (91–95) | Nur geänderte Zeilen/Zähler, Zellen wiederverwenden |
| P8 | mittel | Icons werden bei jedem Aufruf neu erzeugt | `VectorIcons.icon` | Cache nach Name, Größe, Template |
| P9 | mittel | Setter melden Änderungen, auch wenn der Wert gleich bleibt | `AppState` (`displayMode`, `isSidebarCollapsed`, `isInspectorOpen`, `isAdvancedFilterOpen`, Glas) | Gleichheit prüfen |
| P10 | hoch | Detail: Farben bei jedem Layout-Durchgang; 5 Menüs bei jedem Update neu; PDF, Bild und Text auf dem Main Thread geladen; Textvergleich des ganzen OCR-Inhalts pro Tastendruck; etwa 7 Anfragen pro Öffnen, auch für verdeckte Tabs | `DocumentDetailViewController` (319, 350, 409, 1429) | Farben nur bei Erscheinungswechsel, Menüs nur bei Datenänderung, Laden im Hintergrund, Dirty-Flag, Tabs erst bei Bedarf laden |
| P11 | mittel | Seitenleiste, Inspector, Toast, Auswahlleiste und Filterpanel springen | diverse | Kurze Übergänge (0,15–0,2 s), „Bewegung reduzieren“ beachten |
| P12 | mittel | Datumswerte werden für jede Zelle und jede Gruppierung neu geparst | `DocumentGrouper`, Zellen | Ergebnis je Zeichenkette cachen; nur neue Seiten gruppieren |
| P13 | mittel | Kalender baut bei jedem Klick auf einen Termin das ganze Raster neu | `StudiumCalendarViewController` (`selectEvent`, `rebuildCalendarGrid`) | Nur Auswahl alter und neuer Karte ändern |
| P14 | mittel | PDF-Editor kopiert das Dokument und rendert Vorschauen auf dem Main Thread; Vorschau-Schlüssel über Objektadresse kann nach dem Löschen einer Seite das falsche Bild liefern | `PDFPageEditorSheetController` | Vorschauen im Hintergrund, Schlüssel an die Seite binden, Speichern im Hintergrund erzeugen |

## 5. Befunde: Netzwerk, Daten, Cache

| ID | Prio | Befund | Maßnahme |
|---|---|---|---|
| N1 | kritisch | `loadInitialServerData` (910) zeigt Daten erst, wenn alle 9 Anfragen fertig sind; Kaltstart immer leer | Jede Antwort sofort anwenden; letzten Stand je Server lokal zwischenspeichern (nur für den Benutzer lesbar, beim Abmelden löschen) und im Hintergrund auffrischen |
| N2 | hoch | Vorschaubilder teilen sich die 6 Verbindungen mit der API, ohne Begrenzung, Zusammenfassung oder Merker für Fehlschläge; Festplatten-Cache unbegrenzt, Schlüssel ohne Server | Eigene Session mit niedriger Priorität, Bündelung, kurzer Fehlschlag-Cache, Größenlimit, Server im Schlüssel |
| N3 | hoch | `URLSession` schreibt private Antworten in den Standard-`URLCache`; sie überleben die Abmeldung | `urlCache = nil`, vorhandenen Cache einmalig leeren |
| N4 | mittel | Eine serielle Rückruf-Queue für alle JSON-Dekodierungen | Dekodieren auf paralleler Queue |
| N5 | hoch | PDF-Cache: doppelte Downloads bei Klick und Doppelklick, jeder Pfeiltastendruck lädt ein ganzes PDF, Aufräumen synchron beim Start | Laufende Downloads bündeln, Vorabladen verzögern, Aufräumen im Hintergrund |
| N6 | hoch | Nach jedem Speichern oder Bulk-Vorgang springt die Liste auf Seite 1; Scrollposition und Vor/Zurück gehen verloren | Geändertes Dokument im Bestand ersetzen; Neuladen behält Umfang und Position |
| N7 | mittel | Studium-Badges werden für alle geladenen Dokumente erneut geholt; Studium-Seiten laden doppelt | Nur neue IDs; Datenversion nur bei Änderung erhöhen |
| N8 | mittel | `refreshTasks`, `refreshVersionInbox`, `serverTasksDidFinish` lösen Kaskaden voller Updates aus | Mit P1 zusammenfassen |
| N9 | mittel | Jede Suche startet drei Anfragen, alte werden nicht abgebrochen | Abbrechen, Vorschläge nur bei offenem Popover |
| N10 | hoch | Uploads lesen alle Dateien gleichzeitig in den Speicher, ohne Limit (`uploadFiles`, 1197) | Höchstens 2 parallel, Upload aus Datei |
| N11 | niedrig | Dashboard lädt 40 Dokumente, zeigt 6 | Kleine Seite laden |

## 6. Fehler

| ID | Schwere | Fehler | Status |
|---|---|---|---|
| B2 | **Datenverlust** | Eingaben während eines laufenden Speicherns werden überschrieben (`DocumentDetailViewController` 2667) | im Code belegt |
| B3 | hoch | Hintergrund-Update nimmt Inspector-Feldern den Fokus; Menüs ändern sich, während sie offen sind | Fokusverlust **gemessen** |
| B19 | hoch | Hintergrund-Update löscht die Tastaturauswahl im Raster | **gemessen** |
| B4 | hoch | Nach Serverwechsel oder Abmeldung können verspätete Antworten des alten Kontos erscheinen (Aufgaben, Papierkorb, Versionen, Badges, Taxonomien, Ansichten) | im Code belegt |
| B6 | hoch | Datei-Drag: Zeitüberschreitung nach 90 s wird als Erfolg gemeldet; Zugriff auf Zustand außerhalb des Main Threads | im Code belegt |
| B10 | hoch | Auswahl behält nach Filterwechsel unsichtbare Dokumente; Bulk-Aktion trifft sie | im Code belegt |
| B5 | mittel | Fehler beim Nachladen führt am Listenende zu Dauer-Wiederholungen | im Code belegt |
| B7 | mittel | Liste ohne Leer-, Offline- und Fehlerzustand; Raster zeigt bei Ladefehler „Keine Dokumente gefunden“ | im Code belegt |
| B8 | mittel | Löschen der geöffneten Ansicht wechselt das Ziel, lädt aber keine Dokumente (2180) | im Code belegt |
| B9 | mittel | Studium-Zuordnung mit Umbenennung aktualisiert Titel in Liste und Detail nicht (nur im Demo-Modus) | im Code belegt |
| B11 | mittel | Papierkorb auf 100, Aufgaben auf 50 begrenzt, ohne Hinweis; Liste nach Wiederherstellen veraltet | im Code belegt |
| B12 | mittel | Suche: Text bleibt beim Seitenwechsel stehen; Löschen über „x“ und Esc zurücksetzen | zu prüfen |
| B13 | mittel | Doppelklick im Auswahlmodus schaltet mehrfach um | im Code belegt |
| B14 | mittel | Beim Zielwechsel bleiben alte Dokumente stehen, bis die neue Liste da ist | im Code belegt |
| B17 | niedrig | Bulk-Drehen aktualisiert Vorschaubilder erst spät | im Code belegt |
| B15 | niedrig | Menüpunkte sind aktiv, obwohl sie nichts tun können; Info-Text nennt „und neuer“ | im Code belegt |
| B16 | niedrig | Toter Code für macOS 11 (`RedesignTheme` 116, `SidebarViewController` 172) | im Code belegt |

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
