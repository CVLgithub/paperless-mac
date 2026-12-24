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
das Terminpanel im Kalender, das PDF-Fenster (bis auf seinen Toast) und das Anmeldefenster. Auf Seiten, die erst unter der Topbar
beginnen, sind deren Gruppen deckend: Dahinter gäbe es nichts zu sehen.

Das PDF-Fenster hat wie das Hauptfenster keine Titelleiste von macOS: Eine Leiste (52 hoch) trägt Fensterknöpfe,
Titel und Knöpfe, beim Bearbeiten statt des Titels die Werkzeuge. Seite, Zoom und Suche liegen immer unter
der Seite. Beide Leisten und die Seitenleiste haben denselben ruhigen Grund, `bgSidebarSolid`.

### Anzahl der Materialien

Erlaubt sind höchstens fünf `NSVisualEffectView` gleichzeitig. Die Demo-Prüfung `checkGlass` zählt nach.

| Ansicht | Dauerhaft | Höchstens |
| --- | --- | --- |
| Raster, Liste, Startseite | 2 (Seitenleiste, Topbar) | 5 mit Sammelleiste, Toast und Datei-Ablage |
| Dokument | 3 (Seitenleiste, Viewer-Leiste, Inspektor) | 5 mit Toast und Datei-Ablage |
| Übrige Seiten | 1 (Seitenleiste) | 3 mit Toast und Datei-Ablage |

Ein Dialog bringt eines in seinem eigenen Fenster mit. Alle Gruppen der Topbar teilen sich **ein** Material,
das auf ihre Umrisse zugeschnitten ist (`GlassBackdropView`). Nur während die Seitenleiste auf- oder zugeht,
bekommt die linke Gruppe für gut eine halbe Sekunde ein eigenes: Links und rechts bewegen sich dann verschieden.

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

Bis macOS 13 schneidet jede Ansicht ab, was über sie hinausragt. Von einem Schatten bleiben dann nur Reste in den
Ecken, und ein runder Knopf scheint auf einem Viereck zu stehen. Wer einen Schatten, eine Lichtkante oder einen
Fokusring zeigt, ruft deshalb in `layout()` `letOverflow()` auf. Die Demo läuft in der CI so, als wäre sie für macOS 13
gebaut, und `ShadowCheck` meldet jede abgeschnittene Stelle. Hinter Dialoge legt das System eine eigene Fläche mit
kleineren Ecken; `DialogPanel` blendet sie aus.

Wer nicht mehr abschneidet, gilt für das System als sichtbar bis zum Rand der Scroll-Ansicht: `visibleRect` ist dann
größer als die Ansicht selbst. Eine Mausfläche mit `.inVisibleRect` läge über allen Karten zugleich. Für die Maus legt
`followMouse()` deshalb eine unsichtbare Ansicht hinein, die an ihrem Rand abschneidet, und statt `visibleRect` gibt es
`visibleBounds`. `HoverCheck` meldet in der CI jede zu große Fläche und stellt die Maus auf Karten.

Die Lichtkante liegt über dem Inhalt eines Knopfs. Was über seinen Rand ragt, etwa die Zahl an der Glocke, braucht eine
`zPosition` über 1, sonst läuft die Kante hindurch.

Die Ebene mit Kante und Schatten ist ein kleines Bild. Es wird je Radius, Erscheinungsbild und Pixeldichte
einmal gezeichnet, von allen gleichen Flächen geteilt und nur in der Mitte gedehnt. Beim Vergrößern des
Fensters wird daher nichts neu gezeichnet.

Am oberen Rand läuft der Inhalt in 72 pt weich in die Hintergrundfarbe aus (94 → 66 → 28 → 0 %).

## Bewegung

| Feder | Dauer (Ruhe) | 95 % des Wegs | Wofür |
| --- | --- | --- | --- |
| `marker` | 0,39 s | 0,17 s | Auswahl-Marker, Druck-Rückmeldung |
| `appear` | 0,53 s | 0,19 s | Erscheinen, Seitenwechsel, Karte unter der Maus |
| `shell` | 0,57 s | 0,28 s | Seitenleiste, Inspektor, Dokument aus der Karte |

| Was | Weg |
| --- | --- |
| Umschalter, Seitenleiste | Der Marker gleitet zum neuen Eintrag. |
| Knöpfe | Sie geben höchstens 4 % und höchstens 4 pt nach. Zeilen und Links nicht. |
| Sammelleiste, Toast | Größe 94 → 100 % und 18 bzw. 14 pt Weg, dazu Einblenden in 0,14 s |
| Inspektor auf und zu | Er kommt vom Fensterrand, die Kante des Dokuments gleitet mit derselben Feder mit. |
| Popover, Dialog | Der Inhalt folgt mit 6 bzw. 8 pt Weg. |
| Seitenwechsel, Raster ↔ Liste | 8 pt von unten, Deckkraft ab 20 % |
| Dokument aus Karte | Das Dokument wächst aus dem Umriss der Karte. |
| Seitenleiste auf und zu | Kante, Marker und alles auf der Seite daneben gleiten gemeinsam. |

Jede Bewegung lässt sich mittendrin umkehren. Die nächste beginnt beim sichtbaren Wert (`presentation()`)
und behält das Tempo (`SpringRun`). Was hinausgeht, nimmt keine Klicks mehr an. Animiert werden nur
`transform`, `opacity`, `bounds` und `position`. Im Ruhezustand läuft nichts.

### Seitenleiste und Inspektor

- **Der Inhalt der Seitenleiste ist immer 232 pt breit.** Die schmale Leiste zeigt nur seinen linken Teil (68 pt).
  Symbole, Zeilen und Umschalter behalten ihren Platz, und beim Klappen wird in ihr fast nichts neu angeordnet.
  Die Überschriften der Abschnitte werden unsichtbar, ihre Höhe bleibt.
- **Texte sind weg, bevor die Kante sie erreicht.** `EdgeFade` rechnet für jeden Text aus, wann das ist
  (40 bis 140 ms). Beim Aufklappen kommen sie zurück, sobald die Kante vorbei ist.
- **Die Seite daneben wird einmal neu angeordnet.** `LayoutTrace` merkt sich vorher, wo alles war, und lässt es
  von dort zum neuen Platz gleiten. Was am rechten Rand hängt, bleibt stehen. Karten, die in eine andere
  Reihe rutschen, blenden dort ein, statt quer über die anderen zu fliegen.

### Der Umschalter

Er liegt **fest unter den Fensterknöpfen**, auf der Achse der Symbole, offen wie zu am selben Punkt. So lässt
er sich beliebig oft klicken, ohne die Maus zu bewegen, und kommt den Fensterknöpfen nie nahe (14 pt Abstand).
Die Alternative, mit der Kante mitzuwandern, wäre auch ruhig gewesen, aber nach jedem Klick läge er 164 pt
weiter. Der Preis ist eine Kopfzeile mehr in der offenen Leiste (34 pt), in der jetzt „Paperless“ steht.
Klickfläche 46 × 36 pt, Hinweis „Seitenleiste ein-/ausblenden (⌥⌘S)“. Das Gegenstück für den Inspektor sitzt
fest am rechten Ende der Topbar, 46 × 34 pt, ⌥⌘I.

## Symbole der Seitenleiste

Raster 16, gezeichnet auf 18 pt. Alle nutzen dasselbe Feld (etwa 1,75 bis 14,25), eine Strichstärke
(1,35 pt, auf 1x genau eine Pixelreihe) und runde Enden. Die offene Seite zeigt die gefüllte Form mit
ausgesparten Linien, auch in der schmalen Leiste. Neue Symbole brauchen beide Formen (`drawing(of:)` und
`activeDrawing(of:)` in `VectorIcons.swift`), ihr Name beginnt mit `nav`.

## Rahmen von Textfeldern

Vor macOS 14 schneidet jede Ansicht mit Ebene ab, was ihre Unteransichten außerhalb zeichnen. Bilder von
neueren Systemen zeigen das nicht. Deshalb gilt:

- Grund und Rahmen eines Feldes (2 pt, Radius 8, 8 pt Innenabstand) liegen **im** Feld. `alignmentRectInsets`
  richtet den Text aus, nicht den Grund. Beim Fokus ändert sich nur die Farbe, der Text bleibt stehen.
- Was außen liegen muss, also Schatten und der Ring der Tastatur um Knöpfe, ruft `letOverflow()` auf.
  Das öffnet die Ansichten ringsum bis zur nächsten Scroll-Ansicht oder abgerundeten Fläche.
- `checkGlass` prüft am Titelfeld, dass keine umgebende Ansicht zu klein ist.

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
