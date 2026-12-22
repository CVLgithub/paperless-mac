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

„Vorher“ und „Nachher“ stammen aus demselben Vergleichslauf (51086474279, Commit `6e1f94c`). Beide Versionen liefen abwechselnd auf demselben Rechner. Die Ausgangswerte weichen deshalb leicht von der ersten Messung ab, aus der die Ziele abgeleitet sind.

| Aktion | Vorher (ms) | Nachher (ms) | Ziel (ms) | Erreicht |
|---|---:|---:|---:|---|
| Statuswechsel ohne Änderung, Raster | 116,8 | 0,5 | ≤ 3 | ja |
| Statuswechsel ohne Änderung, Liste | 110,3 | 0,1 | ≤ 3 | ja |
| Statuswechsel ohne Änderung, Detail | 22,8 | 0,2 | ≤ 3 | ja |
| Dokument auswählen, Raster | 112,2 | 0,4 | ≤ 10 | ja |
| Dokument auswählen, Liste | 118,2 | 0,3 | ≤ 10 | ja |
| Raster ↔ Liste | 117,9 | 1,3 | ≤ 40 | ja |
| Dashboard ↔ Dokumente | 191,1 | 11,7 | ≤ 60 | ja |
| Studium-Kalender ↔ Dokumente | 204,5 | 5,1 | ≤ 80 | ja |
| Suchergebnis anzeigen | 203,8 | 36,6 | ≤ 60 | ja |
| Sidebar ein-/ausklappen | 135,3 | 12,7 | ≤ 40 | ja |
| Dokument öffnen | 93,8 | 33,3 | ≤ 45 | ja |
| Fenstergröße ändern, Raster | 20,0 | 16,4 | ≤ 14 | **nein**, siehe unten |
| Fenstergröße ändern, Detail | 20,4 | 12,3 | ≤ 14 | ja |
| Scrollen Raster, p95 je Bild | 13,2 | 6,5 | ≤ 8 | ja |
| Scrollen Liste, p95 je Bild | 9,3 | 7,4 | ≤ 8 | ja |
| Start: Fenster mit 400 Dokumenten | 611 | 133 | ≤ 250 | ja |

| Kennzahl | Vorher | Nachher | Ziel | Erreicht |
|---|---:|---:|---:|---|
| Views nach dem Start | 2174 | 444 | ≤ 1000 | ja |
| Speicherbedarf nach dem Durchlauf | 322 MB | 206 MB | ≤ 220 MB | ja |
| Fokus im Inspector übersteht ein Update | nein | ja | ja | ja |
| Tastaturauswahl im Raster übersteht ein Update | nein | ja | ja | ja |

**Fenstergröße ändern, Raster:** Die Rechenzeit fiel in den Vergleichsläufen von rund 19 auf 5–6 ms. Der Rest ist Warten auf den nächsten Bildtakt (16,7 ms bei 60 Hz). Ein Stack-Profil zeigt die Stelle: Ändert sich die Kartenbreite, ändert sich bei gekürzten Titeln der sichtbare Text. `NSTextLayer` zeichnet ihn neu und wartet in `CABackingStoreSynchronize`, bis der Fensterserver den alten Puffer freigibt. In den Messdaten sind alle Titel gekürzt. Titel, die in die Karte passen, werden nicht mehr neu gezeichnet. Umgehen ließe sich das Warten nur mit selbst gerenderten Textbildern; das würde die Textdarstellung ändern, ohne dass mehr Bilder auf dem Schirm ankämen.

**Streuung:** Die CI-Rechner sind unterschiedlich schnell. Über die Läufe lag das Raster-Scrollen (p95) zwischen 4,5 und 8,7 ms, das Listen-Scrollen zwischen 4,0 und 7,8 ms, der Speicherbedarf zwischen 188 und 263 MB. Der höchste Speicherwert entstand vor der letzten Änderung am Vorschau-Cache; einzelne Runden liegen auch danach noch bei bis zu 245 MB.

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

Branch `feat/performance-catalina`, Code-Stand `6e1f94c`. CI-Lauf 51086464865 grün (88 Tests), Benchmark-Lauf 51086474279.

**Neue Prüfungen in der CI**

- `scripts/check_catalina.py` meldet APIs ab macOS 11, Swift Concurrency und SF Symbols.
- Der Demo-Lauf löscht erfundene Dokumente, leert dabei eine ganze Gruppe und stellt alles wieder her. Raster und Liste müssen danach genau den Datenbestand zeigen.
- Unit-Tests für Änderungsvergleich, Bündelung, Cache-Schlüssel und -Limits, Sitzungswechsel, Speichern während weiterer Eingaben, Auswahl nach Filterwechsel und PDF-Seitenreihenfolge.

**Screenshots**

Verglichen wurden alle 16 Demo-Bilder mit Lauf 51065995856 (`feat/thumbs-settings-sidebar`, `6082f27`).

- Sidebar: Der Inhalt sitzt in der CI 10 px tiefer, sonst ist er pixelgleich. Ab macOS 11 gibt das System Tabellen einen eigenen Rand; der Zweig, der ihn aufhob, war der tote Code aus B16. Unter Catalina gibt es diesen Rand nicht.
- Alles außerhalb der Sidebar: 9 Bilder pixelgleich, 6 mit höchstens 195 abweichenden Pixeln an den runden Ecken der Vorschaubilder.
- Bild 08b2: Der eingeblendete Scrollbalken der Einstellungen ist beim Fotografieren schon wieder ausgeblendet. Der Code dafür ist unverändert.

**Nicht geprüft**

- Lauf auf einem echten Mac mit Catalina.
- Betrieb gegen einen echten Server; Netzwerkverhalten ist nur über Unit-Tests mit erfundenen Antworten abgesichert.
- Die Animationen (P11) sind im Code geprüft, aber nicht im Bewegtbild angesehen.
