# Glas und Bewegung

Stand: 23.12.2026. Entwurf zum Anfassen: [`glas-entwurf.html`](glas-entwurf.html).
Alle Zahlen stehen in `Sources/PaperlessCore/GlassStyle.swift` und `Springs.swift`; die Tests dazu
prüfen Kontrast, Geometrie und Federn. Diese Seite erklärt sie nur.

## Regeln

1. Glas ist nur, was über dem Inhalt schwebt und bedient wird. Karten, Zeilen, Seiten und Text bleiben deckend.
2. Kein Glas auf Glas. Knöpfe auf einer Glasfläche bekommen eine Tönung, kein eigenes Material.
3. Innere Radien teilen sich den Mittelpunkt mit den äußeren: innen = außen − Abstand.
4. Text auf Glas nutzt die Farben `…OnGlass`. Die üblichen Grautöne sind dort zu hell.
5. Der neue Zustand gilt sofort. Eine Animation zeigt nur den Weg dorthin.

## Wo Glas ist

| Fläche | Art | Radius | Dahinter |
| --- | --- | --- | --- |
| Seitenleiste | `panel` | 22, Zeilen 11 | Schreibtisch |
| Gruppen der Topbar | `bar` | Kapsel, 34 hoch | Dokumente, Startseite |
| Inspektor als Spalte | `panel` | 22 | Schreibtisch |
| Inspektor schwebend | `panel` | 12 (= 22 − 10) | Dokument |
| Viewer-Leiste | `bar` | Kapsel, 38 hoch | Dokument |
| Sammelleiste | `bar` | Kapsel, 52 hoch | Dokumente |
| Toast | `bar` | Kapsel, 36 hoch | Inhalt |
| Datei-Ablage | `sheet` | 24 | Fenster |
| Dialoge | `sheet` | 24 | Fenster darunter |
| Popovers | `sheet` | System | bringt das System mit |

Kein Glas haben: Karten, Listen, Filterleiste, Seiten für Einstellungen, Aufgaben, Verwaltung und Studium,
das Terminpanel im Kalender, das PDF-Fenster und das Anmeldefenster. Auf Seiten, die erst unter der Topbar
beginnen, sind deren Gruppen deckend: Dahinter gäbe es nichts zu sehen.

### Anzahl der Materialien

Erlaubt sind höchstens fünf `NSVisualEffectView` gleichzeitig. Die Demo-Prüfung `checkGlass` zählt nach.

| Ansicht | Dauerhaft | Höchstens |
| --- | --- | --- |
| Raster, Liste, Startseite | 2 (Seitenleiste, Topbar) | 5 mit Sammelleiste, Toast und Datei-Ablage |
| Dokument | 3 (Seitenleiste, Viewer-Leiste, Inspektor) | 5 mit Toast und Datei-Ablage |
| Übrige Seiten | 1 (Seitenleiste) | 3 mit Toast und Datei-Ablage |

Ein Dialog bringt eines in seinem eigenen Fenster mit. Alle Gruppen der Topbar teilen sich **ein** Material,
das auf ihre Umrisse zugeschnitten ist (`GlassBackdropView`).

## Aufbau einer Glasfläche

Von unten nach oben: Material des Systems → Tönung → Inhalt. Darüber liegt eine Ebene mit Schatten,
Haarlinie, Lichtkante und Lichtsaum.

| | Hell | Dunkel |
| --- | --- | --- |
| Tönung `bar` | `#FFFFFF` 56 % | `#1C1C20` 66 % |
| Tönung `panel` | `#F4F4F8` 62 % | `#1B1B1F` 68 % |
| Tönung `sheet` | `#FAFAFC` 74 % | `#202024` 76 % |
| Lichtkante oben / Seite / unten (weiß, 1 pt) | 100 / 42 / 62 % | 42 / 10 / 20 % |
| Lichtsaum innen (weiß, 4 pt) | 55 % | 7 % |
| Haarlinie außen (schwarz, 0,5 pt) | 14 % | 55 % |

Schatten haben zwei Teile: schmal für die Auflage, weit für die Höhe (Versatz / Weichzeichner / Deckung hell / dunkel).

| | Auflage | Höhe |
| --- | --- | --- |
| Topbar | 0,5 / 1,5 / 10 / 34 % | 3 / 8 / 12 / 34 % |
| Schwebende Leisten | 0,5 / 1,5 / 10 / 36 % | 8 / 18 / 16 / 52 % |
| Seitenleiste, Inspektor | 0,5 / 1,5 / 8 / 30 % | 7 / 18 / 10 / 38 % |

Die Ebene mit Kante und Schatten ist ein kleines Bild. Es wird je Radius, Erscheinungsbild und Pixeldichte
einmal gezeichnet, von allen gleichen Flächen geteilt und nur in der Mitte gedehnt. Beim Vergrößern des
Fensters wird daher nichts neu gezeichnet.

Am oberen Rand läuft der Inhalt in 72 pt weich in die Hintergrundfarbe aus (94 → 66 → 28 → 0 %).

## Bewegung

| Feder | Dauer (Ruhe) | 95 % des Wegs | Wofür |
| --- | --- | --- | --- |
| `marker` | 0,39 s | 0,17 s | Auswahl-Marker, Druck-Rückmeldung |
| `appear` | 0,53 s | 0,19 s | Erscheinen, Seitenwechsel, Karte unter der Maus |
| `shell` | 0,57 s | 0,28 s | Seitenleiste, Dokument aus der Karte |

| Was | Weg |
| --- | --- |
| Umschalter, Seitenleiste | Der Marker gleitet zum neuen Eintrag. |
| Knöpfe | Sie geben höchstens 4 % und höchstens 4 pt nach. Zeilen und Links nicht. |
| Sammelleiste, Toast | Größe 94 → 100 % und 18 bzw. 14 pt Weg, dazu Einblenden in 0,14 s |
| Inspektor | 24 pt von rechts |
| Popover, Dialog | Der Inhalt folgt mit 6 bzw. 8 pt Weg. |
| Seitenwechsel, Raster ↔ Liste | 8 pt von unten, Deckkraft ab 20 % |
| Dokument aus Karte | Das Dokument wächst aus dem Umriss der Karte. |
| Seitenleiste auf und zu | Fläche, Marker und Seite gleiten gemeinsam. |

Jede Bewegung lässt sich mittendrin umkehren. Die nächste beginnt beim sichtbaren Wert (`presentation()`)
und behält das Tempo (`SpringRun`). Was hinausgeht, nimmt keine Klicks mehr an. Animiert werden nur
`transform`, `opacity`, `bounds` und `position`. Im Ruhezustand läuft nichts.

## Barrierefreiheit

- **Kontrast:** mindestens 4,5:1 für Text auf jeder Glasart über Schwarz und Weiß, hell und dunkel.
  Knappster Wert: Rot auf `bar` in Hell mit 4,7:1. Gerechnet wird mit einem Material, das zur Hälfte deckt.
  Diese Zahl ist eine Annahme; am echten Mac ist sie nicht nachgemessen.
- **„Transparenz reduzieren“ oder ⌥⌘G aus:** deckende Farben mit ruhiger Linie, kein Material.
- **„Kontrast erhöhen“:** deckende Farben mit kräftiger Linie. Das geht auch dem Schalter ⌥⌘G vor.
- **„Bewegung reduzieren“:** keine Wege und keine Blenden.

Glas und Kontrast wechseln ohne Neustart (`GlassEnvironment`).

## Grenzen gegenüber echtem Liquid Glass

Die App läuft ab macOS 10.15. `NSGlassEffectView` gibt es dort nicht. Deshalb fehlen:

- Lichtbrechung am Rand. Eine Kante aus Licht und Saum deutet sie an.
- Glanzlichter, die der Maus oder der Neigung folgen.
- Verschmelzen benachbarter Glasflächen.
- Tönung, die sich dem Inhalt anpasst. Die Tönung ist fest und so gewählt, dass Text immer lesbar bleibt.
- Freie Wahl von Weichzeichner und Sättigung. Beides bestimmen die Materialien des Systems
  (`hudWindow`, `sidebar`, `popover`). Der Entwurf im Browser ahmt sie nur nach.
