# Paperless für macOS (Prototyp für macOS 10.15 Catalina)

Ein nativer macOS-Prototyp in Swift (AppKit + PDFKit) für Paperless-ngx (API v10), gezielt entwickelt für **macOS Catalina 10.15 (Intel `x86_64`)** und neuer. Ziel dieses Prototyps ist es, das Gefühl und die Flüssigkeit einer nativen macOS-Oberfläche im Paperless-Redesign-Stil direkt auf älterer Hardware mit der Website im Browser zu vergleichen.

## Enthaltene Funktionen
- **Nur-Lesen-Modus (technisch erzwungen):** Der API-Client erlaubt ausschließlich `GET`-Anfragen; einzige Ausnahme ist `POST /api/token/` zur Anmeldung (inkl. MFA/TOTP).
- **Anmeldung & Schlüsselbund:** Server-Adresse standardmäßig `https://paperless.pi` (änderbar). API-Tokens werden ausschließlich im macOS-Schlüsselbund gespeichert, niemals im Klartext und niemals im Log.
- **Seitenleiste & Navigation:** Posteingang (mit Zähler), Alle Dokumente, Gespeicherte Ansichten (Favoriten), Tags, Korrespondenten und Dokumenttypen.
- **Dokumentliste & Suche:** Raster- (Karten) und Listenansicht mit wiederverwendeten Zellen, asynchronem Downsampling-Thumbnail-Cache, Nachladen beim Scrollen, Zeitgruppierung (*Heute hinzugefügt*, *Diese Woche*, *Älter*), Sortierung und Schnellfilter-Pills (Rechtsklick oder ⌥-Klick zum Ausschließen).
- **Native PDF-Ansicht (PDFKit):** Seitenübersicht links, schwebende Glas-Leiste unten (Seite/Zoom), ausklappbarer Nur-Lesen-Inspektor rechts.
- **Herausziehen (Drag & Drop):** Dokumente lassen sich aus Raster, Liste und aus dem PDF-Inspektor in Finder, Mail oder Browser-Upload-Felder ziehen.
  - Sobald eine Datei lokal im Cache liegt (automatisch im Demo-Modus, beim Öffnen im PDF-Viewer und beim Vorladen nach Auswahl), wird direkt eine echte lokale `file://`-Datei übergeben — damit akzeptieren auch Browser-Upload-Felder (Firefox/Chrome/Safari) den Drop.
  - Nicht vorgeladene Karten nutzen `NSFilePromiseProvider` (funktioniert asynchron für Finder/Mail) und laden die Datei parallel für einen eventuellen Browser-Drag lokal vor.
- **Glas-Effekte im A/B-Vergleich:** Maximal 2–4 große `NSVisualEffectView`-Flächen (Seitenleiste, Topbar, Viewer-Leiste/Inspektor) statt Dutzender Unschärfe-Flächen pro Karte. Über **Ansicht → Glas-Effekte aktivieren (`⌥⌘G`)** lassen sich die Glas-Effekte live abschalten.
- **Demo-Ansicht:** Frei erfundene deutsche Beispieldokumente mit on-the-fly erzeugten PDFs, um die Oberfläche komplett ohne Server zu testen.

## Download & erster Start (Gatekeeper-Hinweis)
1. Öffne im GitHub-Repository den Reiter **Actions** → wähle den neuesten grünen **Build & Test macOS 10.15 Prototype**-Lauf → lade das Artefakt **`PaperlessMac-macos10.15-x86_64`** herunter.
2. Entpacke die ZIP-Datei (darin liegt **`PaperlessMac.app`**) und ziehe die App bei Bedarf in `/Programme`.
3. Da die App ohne kostenpflichtiges Apple-Entwicklerkonto **ad-hoc signiert** ist, blockiert macOS Gatekeeper beim ersten Doppelklick den Start mit einem Hinweis auf einen nicht verifizierten Entwickler:
   - **Variante A (Finder):** **Rechtsklick** auf `PaperlessMac.app` → **Öffnen** → im Dialog erneut **Öffnen** bestätigen.
   - **Variante B (Terminal):**
     ```bash
     xattr -dr com.apple.quarantine /Pfad/zu/PaperlessMac.app
     open /Pfad/zu/PaperlessMac.app
     ```

## Hinweis zu HTTPS & privater CA (`https://paperless.pi`)
Die App deaktiviert die TLS-Zertifikatsprüfung **nicht**. Wenn dein Paperless-Server ein Zertifikat einer eigenen privaten CA verwendet und dieses noch nicht im macOS-Schlüsselbund hinterlegt ist (Firefox nutzt oft einen eigenen Zertifikatsspeicher), zeigt die App beim Verbinden eine verständliche Fehlermeldung. Importiere in diesem Fall das CA-Zertifikat in die **Schlüsselbundverwaltung** (Schlüsselbund *System* → Zertifikat öffnen → *Vertrauen* → *Immer vertrauen*).

## Bekannte Lücken des Prototyps
- **Bewusst nicht enthalten:** Hochladen, Metadaten bearbeiten, Löschen, Mehrfachauswahl/Bulk-Aktionen, Studium-Bereich.
- **Nicht-PDF-Vorschauen:** PDFs werden nativ in `PDFKit` angezeigt; reine Textdateien als Textvorschau. Für sonstige Formate steht Export/Drag-Out bereit.
- **Erst-Drag auf Browser-Upload-Feld:** Wenn eine Karte direkt aus dem Raster ohne vorheriges Anklicken/Öffnen in ein Browser-Upload-Feld gezogen wird, unterstützt der Browser ggf. kein `NSFilePromiseProvider`. Lösung: Karte einmal anklicken (lädt im Hintergrund lokal vor), PDF kurz öffnen oder aus dem Datei-Chip im Inspektor ziehen.
- **Echte Catalina-Prüfung:** Der CI-Build prüft Architektur (`x86_64`), Deployment Target (`minos 10.15`), verlinkte Systembibliotheken und Unit-Tests; Laufzeitverhalten und subjektive Flüssigkeit auf echter Catalina-Hardware müssen auf dem Ziel-Mac getestet werden.
