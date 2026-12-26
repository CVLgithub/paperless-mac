# Paperless für macOS (Vollausbau für macOS 10.15 Catalina)

Eine native macOS-App in Swift (**AppKit + PDFKit**) für **Paperless-ngx (API v10)** und das **Paperless-Redesign inkl. Studium-Integration**, gezielt entwickelt für **macOS Catalina 10.15 (Intel `x86_64`)** und neuer – ohne SwiftUI, ohne Swift Concurrency (`libswift_Concurrency`) und ohne macOS-11+-Pflicht-APIs.

## Enthaltene Funktionen

### Paperless-API v10 & Sicherheit
- **Vollständige Paperless-API v10** (`Accept: application/json; version=10`, `Authorization: Token …`) inkl. Schreiben, Multipart-Upload mit Live-Fortschritt, Metadaten, Notizen, Vorschlägen, Nächster ASN, Verlauf, Bulk-Operationen, Dokumentversionen, Taxonomien, Gespeicherten Ansichten, Aufgaben, Papierkorb, Globaler Suche, Autocomplete, UI-Settings und Freigabelinks.
- **Anmeldung & Schlüsselbund:** Server-Adresse frei wählbar (Standard `https://paperless.pi`), MFA/TOTP-Unterstützung; API-Tokens werden ausschließlich im macOS-Schlüsselbund gespeichert, niemals im Klartext oder in Logs. Strenge TLS-Zertifikatsprüfung mit deutscher Hilfemeldung.
- **Vollständiger lokaler Demo-Modus:** Frei erfundene deutsche Beispieldokumente + fiktive Universitäts-Studium-Daten mit lokaler Simulation aller Schreibaktionen (Bearbeiten, Upload, Bulk, Papierkorb, Versionen, Studium-Termine & Probleme) ohne Serververbindung.

### Startseite, Aufgaben & Papierkorb
- **Startseite (Dashboard):** KPI-Karten (Dokumente, Posteingang, Tags, Korrespondenten), Posteingang-Schnellzugriff, angeheftete Dashboard-Ansichten mit Dokument-Vorschaukarten und zuletzt hinzugefügte Dokumente.
- **Zuletzt geöffnet:** Bis zu 8 Dokumente mit der Seite, auf der du aufgehört hast („Seite 12 von 48“), getrennt je Server und Konto.
- **Upload-Fortschritt & Aufgaben:** Topbar-Aktivitäts-Pill mit Live-Fortschritts-Popover sowie vollständige Aufgabenansicht (Filter *Alle / Aktiv / Aufmerksamkeit / Abgeschlossen*, einzeln oder gesamt quittieren, verknüpftes Dokument öffnen).
- **Papierkorb:** Gelöschte Dokumente einzeln oder mehrfach wiederherstellen sowie mit Sicherheitsabfrage endgültig löschen oder den gesamten Papierkorb leeren.
- **Posteingang abarbeiten:** Der Knopf auf der Startseite öffnet das erste Dokument im Posteingang. „Erledigt“ (`⌘⏎`) speichert, nimmt es aus dem Posteingang und öffnet das nächste, „Überspringen“ (`⇧⌘⏎`) lässt es unverändert. Eine Leiste zeigt, wie viele noch warten.
- **Vorschläge auf einmal:** „Alle Vorschläge übernehmen“ im Inspektor füllt leere Felder und ergänzt Tags, ohne etwas zu überschreiben oder zu speichern. „Aus dem Posteingang nehmen“ gibt es auch im Kontextmenü und für die Auswahl.

### Upload (Drag-In), Drag-Out & Massenaktionen (Bulk)
- **Globales Drag-In & Upload-Dialog (`⌘U`):** PDFs, Bilder oder Textdateien direkt ins App-Fenster ziehen (mit schwebendem Glas-Overlay) oder über den „Hochladen“-Button mit optionalen Metadaten (Titel, Datum, Korrespondent, Typ, Speicherpfad, ASN, Tags) hochladen.
- **Aus anderen Apps übernehmen:** Im Finder „Öffnen mit → Paperless“, Dateien auf das Dock-Symbol ziehen, *Dienste → In Paperless hochladen* oder `⌘V` für kopierte Dateien, Bilder und PDFs. Alles landet zuerst im Upload-Dialog, auch wenn die App erst startet oder noch die Anmeldung offen ist.
- **Vom iPhone oder iPad scannen (Continuity Camera):** Im Upload-Dialog oder im Menü *Ablage*. Die App behält einen Scan, bis der Server ein Dokument daraus gemacht hat; klappt das nicht, kommt er in den Dialog zurück. Bevor er verloren ginge, fragt sie nach und sichert ihn auf Wunsch auf dem Mac.
- **Überwachter Ordner:** In den Einstellungen unter *Automatisch hochladen* einen Ordner wählen, zum Beispiel den des Scanners. Neue PDFs, Bilder und Texte landen von selbst in Paperless, jede Datei nur einmal und nichts, was Paperless schon hat, auf Wunsch gleich mit Tags. Erst wenn der Server ein Dokument daraus gemacht hat, kommt die Datei in den Unterordner „Hochgeladen“; gelöscht wird nie etwas. Funktioniert, solange die App läuft.
- **Mitteilungen:** Auf Wunsch meldet macOS fertige und fehlgeschlagene Uploads, während eine andere App vorn ist. Ein Klick öffnet das Dokument.
- **Herausziehen (Drag-Out):** Echte lokale `file://`-Dateien für Finder, Mail und Browser-Upload-Felder (mit automatischem Hintergrund-Vorladen & `NSFilePromiseProvider`-Fallback).
- **Vorschau mit der Leertaste (Quick Look):** Im Raster und in der Liste zeigt die Leertaste das markierte Dokument im Vorschaufenster von macOS, die Pfeiltasten blättern weiter. Sind im Auswahlmodus Dokumente angehakt, zeigt sie genau diese. Auch als „Vorschau“ im Kontextmenü.
- **Auswahl & schwebende Glas-Bulk-Leiste:** Auf der Startseite, im Raster, in der Liste und im Papierkorb erscheint der Auswahlkreis, sobald die Maus auf einem Dokument steht. Während einer Auswahl zeigen ihn alle Dokumente; mit dem letzten abgewählten ist sie vorbei. Raster und Liste haben dafür auch *Auswählen / Fertig*. Die Leiste gibt es überall außer im Papierkorb; sie unterstützt Tags hinzufügen/entfernen, Korrespondent, Dokumenttyp, Speicherpfad, Drehen (90°/180°/270°), Neu verarbeiten (OCR), Zusammenführen (mit Reihenfolge, Name und Vorschau; auf Wunsch nur im PDF-Fenster öffnen, ohne ein Dokument anzulegen), Als Versionen zusammenführen und in Papierkorb verschieben.
- **Auswahl herunterladen und Felder setzen:** Die Leiste sichert die Auswahl als ZIP-Datei oder als einzelne Dateien in einen Ordner, ohne dort etwas zu überschreiben. „Eigene Felder…“ setzt oder entfernt Felder bei allen auf einmal und sagt vorher, welche Werte ersetzt werden.
- **Kontextmenü und Ziehen:** Tags, Korrespondent, Dokumenttyp, Freigabelink und Teilen stehen im Kontextmenü; auf einem angehakten Dokument gilt es für die ganze Auswahl. Dokumente lassen sich auch auf ein Tag, einen Korrespondenten, einen Dokumenttyp oder den Papierkorb in der Seitenleiste ziehen. In Leiste und Menü bleiben Dokumente, die du nur ansehen darfst, wie sie sind und werden genannt.
- **Rückgängig (`⌘Z`):** Papierkorb, gespeicherte Angaben, Sammeländerungen und „Erledigt“ lassen sich zurücknehmen, bis zu 20 Schritte. Jedes Dokument bekommt seinen eigenen alten Stand. Was seitdem woanders geändert wurde, bleibt, und die App sagt es.

### Vollständige Dokument-Detailansicht, Versionen & PDF-Werkzeuge
- **Native PDFKit-Ansicht:** Seitenübersicht, schwebende Glas-Leiste unten (Seite, Zoom, Archiv/Original-Umschalter, Drucken `⌘P` via `NSPrintOperation`, PDF-Seiten-Editor, Ähnliche Dokumente `more_like_id`), Banner für ältere Versionen sowie Entsperr-Dialog für passwortgeschützte PDFs.
- **Weiterlesen:** Dokumente öffnen sich auf der letzten Seite, dazu Inhaltsverzeichnis neben den Seiten und Doppelseite, auch im PDF-Fenster. Haupt- und PDF-Fenster öffnen sich dort, wo sie zuletzt waren.
- **Bearbeitbarer 5-Tab-Inspektor:**
  - *Details:* Titel, Datum, Korrespondent, Dokumenttyp, Speicherpfad, ASN + „Nächste ASN“, Tags, Benutzerdefinierte Felder (alle 10 Datentypen), Vorschläge-Chips zum Übernehmen, Datei-Drag-Chip und Studium-Termin-Karte.
  - *Notizen:* Notizen lesen, anlegen und löschen.
  - *Versionen:* Versionsverlauf anzeigen, ältere Versionen öffnen, neue Version hochladen, umbenennen, löschen + **Inbox** (Glocken-Popover in der Topbar mit Ungelesen-Zähler): neue Versionen und Dokumente, die Paperless selbst zusammengeführt hat.
  - *Inhalt (OCR):* Durchsuchbarer und bearbeitbarer OCR-Text.
  - *Info:* Datei-Metadaten, Audit-Verlauf und **Freigabelinks** (erstellen mit Ablauf & Archiv/Original, Link kopieren, löschen).
- **PDF-Seiten-Editor (PDFKit):** Seiten im Gitter 90° links/rechts drehen, umsortieren oder löschen und als **Neue Version** oder **Neues Dokument** speichern. Das Inhaltsverzeichnis folgt dabei den Seiten.

### Globale Suche, Erweiterte Filter & Verwaltung
- **Globale Live-Suche (`⌘F`):** Popover mit Autocomplete-Chips und gruppierten Treffern (Dokumente, Gespeicherte Ansichten, Tags, Korrespondenten, Dokumenttypen, Speicherpfade, Benutzerdefinierte Felder).
- **Erweiterte Filter & Gespeicherte Ansichten:** Datumsbereiche (Erstellt/Hinzugefügt), Tags (alle/mind. eins/ohne), Speicherpfade, ASN, Benutzerdefinierte Felder sowie „Ansicht speichern“ (Favorit / Startseite).
- **Stammdaten-Verwaltung:** Vollständige CRUD-Ansichten für Tags (mit Farbpicker & Posteingang-Flag), Korrespondenten, Dokumenttypen, Speicherpfade, Benutzerdefinierte Felder, Gespeicherte Ansichten und Freigabelinks.

### Kompletter Studium-Bereich (`/api/studium/`)
- **Seitenleiste:** Sektion *Studium* mit *Kalender*, *Termine* und *Probleme* (inkl. Problem-Zähler-Badge).
- **Touchpad im Kalender:** Mit zwei Fingern nach links oder rechts wischen blättert um eine Woche bzw. einen Monat; die nächste Seite folgt dabei den Fingern. Auseinanderziehen öffnet aus dem Monat die Woche des Tages unter dem Zeiger, Zusammenziehen führt zurück zum Monat.
- **API-Level-2-Kompatibilität:** Automatische Prüfung über `GET /api/studium/meta/` mit Server-Hinweisbanner bei älteren Servern und sicherem Level-2-Gate für Dry-Run-Vorschauen (`?dry_run=1`), ausgeblendete Hinweise und manuelle Zuordnungen.
- **Funktionen:** Studium-Badges auf Dokumentkarten & Listenzeilen, Dokument-Termin-Zuordnung im Inspektor & Zuordnungs-Sheet (mit Live-Titelvorschau), Wochen-/Monatskalender, Terminliste mit Detailpanel (Anwesenheit, Ausgefallen, Erledigt, Offene Nummern, Lückendokumente), Probleme/Hinweise/Manuelle Zuordnungen sowie Studium-Einstellungen (Kalender-Sync, Serien & Vorlesungsfreie Zeiten mit Dry-Run-Vorschau).

### Menüs links oben
- **Ablage, Bearbeiten, Ansicht:** Hochladen, zuletzt geöffnete Dokumente, Sichern (auch „und nächstes öffnen“), Exportieren, Teilen, Sortierung, erweiterte Filter, Zoom, Doppelseite, Vollbild und Erscheinungsbild.
- **Gehe zu:** Alle Seiten mit Anzahl, gespeicherte Ansichten (`⌥⌘1` bis `⌥⌘9`), Stammdaten und Verwaltung.
- **Dokument:** Vorschau, vorheriges und nächstes Dokument, Posteingang abarbeiten, Archivversion oder Original, erkannter Text, Datei-Info, PDF-Werkzeuge und PDF-Seiten sowie alle Aktionen für ausgewählte Dokumente.
- **Studium:** Seiten des Studiums, heutiger Tag, Woche oder Monat, Kalender-Abgleich.
- **Hilfe:** Das Suchfeld findet jeden Befehl über seinen Namen.

### Symbol rechts oben in der Menüleiste
- **Auf einen Blick:** Anzahl im Posteingang, beim Hochladen ein Fortschrittsring. Das Menü zeigt die neuesten Dokumente im Posteingang, die nächsten Termine, offene Punkte und zuletzt geöffnete Dokumente.
- **Hochladen:** Dateien auf das Symbol ziehen.
- **Ohne Fenster:** Solange das Symbol an ist, läuft die App nach dem Schließen des Fensters weiter und fragt den Server alle 5 Minuten nach neuen Zahlen. Auch der überwachte Ordner und die Mitteilungen arbeiten dann weiter. `⌘Q` beendet sie. Ausschalten unter *Einstellungen → Darstellung* oder im Menü *Ansicht*; dann endet die App wie früher mit dem letzten Fenster.

### Einstellungen (`⌘,` oder Zahnrad unten in der Seitenleiste)
- **Darstellung:** Erscheinungsbild (Automatisch / Hell / Dunkel), Raster oder Liste, Glas-Effekte, Symbol in der Menüleiste.
- **Konto & Server, Verwaltung, Speicher:** Server wechseln, abmelden, Stammdaten, Studium, Zwischenspeicher leeren.
- **Server-Verwaltung:** Workflows, E-Mail, Konfiguration, Benutzer & Gruppen und Protokolle öffnen sich im Browser, sichtbar je nach Rechten des Kontos.

### Vorschaubilder
Paperless liefert Vorschaubilder als WebP, das macOS erst ab Version 11 selbst dekodiert. Die App bringt deshalb den Decoder von libwebp mit (`Sources/CWebPDecoder`). Auf der Festplatte behält sie die Bilder verkleinert als JPEG, damit sie nur einmal dekodiert werden; Bilder mit durchsichtigen Stellen bleiben, wie sie sind. Auf Retina-Bildschirmen laden die Karten doppelt so große Bilder.

## Tastenkürzel (Auswahl)
- `⌘,` — Einstellungen
- `⌘U` — Dokumente hochladen
- `⌘S` / `⇧⌘S` — Sichern / Sichern und nächstes Dokument öffnen
- `⌘F` / `⌥⌘F` — Globale Suche fokussieren / erweiterte Filter
- `⌘V` — Kopierte Dateien, Bilder oder PDFs hochladen (außerhalb von Textfeldern)
- `⌘Z` — Letzte Aktion an Dokumenten zurücknehmen (in Textfeldern und im PDF-Editor gilt es dort)
- `⌘1` / `⌘2` — Raster- / Listenansicht
- `⌘E` / `⌘P` — Dokument exportieren / drucken
- `⌥⌘↑` / `⌥⌘↓` — Vorheriges / nächstes Dokument
- `⌘+` / `⌘-` / `⌘9` — Vergrößern / verkleinern / passend zoomen
- `⇧⌘M` / `⌥⌘A` — Dokumente auswählen / alle geladenen auswählen
- `⌘⌫` — Dokument oder Auswahl in den Papierkorb
- `⌥⌘S` / `⌥⌘I` — Seitenleiste / Inspektor ein- oder ausblenden
- `⌥⌘G` — Glas-Effekte (`NSVisualEffectView`) im Live-Vergleich ein- oder ausschalten
- `⇧⌘H` / `⇧⌘I` / `⇧⌘A` — Startseite / Posteingang / Alle Dokumente
- `⌥⌘1` bis `⌥⌘9` — Gespeicherte Ansichten
- `⇧⌘K` / `⇧⌘T` / `⌘T` — Studium Kalender / Termine / heute im Kalender
- `⌥⌘←` / `⌥⌘→` — Woche oder Monat zurück / vor
- `⌥⌘0` — Hauptfenster zeigen
- `Leertaste` oder `⌘Y` — Vorschau des markierten Dokuments öffnen oder schließen; `Eingabetaste` öffnet es, im Auswahlmodus hakt sie es an
- `Esc` — Vorschau, Detailansicht oder Auswahlmodus schließen

## Download & erster Start (Gatekeeper-Hinweis)
1. Öffne im GitHub-Repository die [neueste Veröffentlichung](https://github.com/CVLgithub/paperless-mac/releases/latest) und lade die ZIP-Datei **`PaperlessMac-v…-macos10.15-x86_64.zip`** herunter.
2. Entpacke die ZIP-Datei (darin liegt **`PaperlessMac.app`**) und ziehe die App bei Bedarf in `/Programme`.
3. Da die App ohne Apple-Developer-ID **ad-hoc signiert** ist, beim ersten Start Gatekeeper freigeben:
   - **Variante A (Finder):** **Rechtsklick** auf `PaperlessMac.app` → **Öffnen** → im Dialog erneut **Öffnen** bestätigen.
   - **Variante B (Terminal):**
     ```bash
     xattr -dr com.apple.quarantine /Pfad/zu/PaperlessMac.app
     open /Pfad/zu/PaperlessMac.app
     ```

## Updates
Die App sucht einmal am Tag bei GitHub nach einer neuen Version ([Sparkle](https://sparkle-project.org) 2.9.6, die letzte Reihe für Catalina). „Installieren“ lädt sie, ersetzt die alte und startet neu. Von Hand geht es über **Paperless → Nach Updates suchen…**, die Schalter stehen unter **Einstellungen → Updates**.

- Dafür muss die App im Ordner **Programme** liegen.
- Wegen der Ad-hoc-Signatur kann macOS nach einem Update einmal nach dem Schlüsselbund fragen: Mac-Passwort eingeben und **Immer erlauben** wählen.
- Versionen bis 1.0.2 kennen noch keine Updates und müssen einmal von Hand ersetzt werden.

**Veröffentlichen:** In `scripts/package_app.sh` Version **und** Build-Nummer erhöhen, die Neuerungen in `docs/releases/v<Version>.md` schreiben (die App zeigt sie vor dem Update) und den Tag `v<Version>` pushen. `release.yml` signiert die ZIP-Datei und die Liste `appcast.xml` mit dem Secret `SPARKLE_PRIVATE_KEY`. Geht dieser Schlüssel verloren, müssen alle Nutzer einmal von Hand aktualisieren.

## Hinweis zu HTTPS & privater CA (`https://paperless.pi`)
Die App deaktiviert die TLS-Zertifikatsprüfung **nicht**. Wenn dein Paperless-Server ein Zertifikat einer eigenen privaten CA verwendet und dieses noch nicht im macOS-Schlüsselbund hinterlegt ist, importiere das CA-Zertifikat in die **Schlüsselbundverwaltung** (Schlüsselbund *System* → Zertifikat öffnen → *Vertrauen* → *Immer vertrauen*).

## Catalina-Kompatibilität & CI-Prüfungen
Jeder CI-Lauf auf `macos-15` (Xcode 16.4) prüft automatisch:
- `swift test` für alle `PaperlessCoreTests` (API v10 Read/Write-Mocks, Multipart-Builder, Filterregeln, `DemoStore`, Studium-API-Level-2-Gate, Studium-Logik & `StudiumDemoStore`),
- `swift build -c release --arch x86_64`,
- `lipo -info` (`x86_64`), `vtool -show-build` (`minos 10.15`), `otool -L` (nur Catalina-Systembibliotheken und das mitgelieferte Sparkle, kein `libswift_Concurrency`), `codesign --verify`,
- ein echtes Update der App von einem Server auf dem Runner; veränderte Dateien müssen abgelehnt werden,
- automatische Demo-UI-Screenshots (ausschließlich mit erfundenen Beispieldaten).
