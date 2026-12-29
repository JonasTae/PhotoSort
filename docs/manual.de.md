# PhotoSort

[English](manual.md)

Eine Mac-App, die ähnliche Fotos vergleicht und dir hilft, aus jeder Serie die schönsten zu behalten. Die Fotos kommen
aus der Fotos-App, aus Ordnern, vom iPhone, oder von einem eigenen Fotoserver. **Alles läuft auf deinem Mac.**
Die Bewertung macht Apples eingebaute Bilderkennung, die Fotos werden nirgends hochgeladen.

## Installieren

PhotoSort braucht macOS 26 oder neuer und einen Mac mit Apple-Chip (M1 oder neuer). Lade das DMG von der Seite
[Releases](https://github.com/JonasTae/PhotoSort/releases), öffne es und zieh **PhotoSort** in den Ordner „Programme“.

Beim ersten Öffnen fragt macOS, ob du eine App aus dem Internet wirklich öffnen möchtest. Klicke auf **Öffnen**.

## Sprache

PhotoSort richtet sich nach der Sprache deines Mac. Es gibt Deutsch und Englisch, bei jeder anderen Sprache erscheint Englisch.
Selbst wählen kannst du die Sprache unter **Einstellungen**, **Allgemein**.

## Bildquellen

In der Seitenleiste stehen nur deine eigenen Quellen. Weitere fügst du unten links mit **Quelle hinzufügen** dazu.
Einen Ordner kannst du auch aus dem Finder ins Fenster oder auf das Symbol im Dock ziehen. Zum Ausprobieren gibt es
unter **Hilfe**, **Beispielalbum öffnen** ein Album mit gezeichneten Fotos.
Mit einem Rechtsklick auf eine Quelle kannst du sie **aktualisieren** oder **entfernen**. Beim Entfernen löscht PhotoSort alles, was es von dort geladen hat. Deine Fotos bleiben, und deine Auswahl ist wieder da, wenn du die Quelle erneut hinzufügst. Im Zugangsformular steht jeweils, wo du die Angaben findest.

- **Immich**: Adresse (z. B. `http://192.168.178.50:2283`) und API-Schlüssel eintragen. Den Schlüssel erstellst du in
  Immich unter Profilbild, **Kontoeinstellungen**, **API-Schlüssel**. Nötige Rechte: `album.read`, `asset.read`,
  `asset.view`, `albumAsset.delete`, `albumAsset.create`. Zum Drehen der Originale (ab Immich 2.5) zusätzlich
  `asset.edit.get`, `asset.edit.create`, `asset.edit.delete`, zum Sichern von Fotos mit offenen Augen `asset.download`
  und `asset.upload`. Gespeichert wird nur ein Zugang, der funktioniert.
  Fragt macOS nach dem Zugriff auf Geräte im lokalen Netzwerk, erlaube ihn.
- **Fotos-App**: **Zugriff auf Fotos erlauben** klicken und den Dialog bestätigen. Bilder, die nur in iCloud liegen,
  werden beim Öffnen nachgeladen. Hast du abgelehnt, schaltest du den Zugriff in den Systemeinstellungen unter
  **Datenschutz & Sicherheit**, **Fotos** ein.
- **Ordner**: Mit **+** hinzufügen oder hineinziehen, auf Wunsch mit Unterordnern. Jeder Ordner erscheint wie ein Album. Versteckte
  Ordner und Mediatheken anderer Programme werden übergangen. Das geht auch mit iCloud Drive, Google Drive, Dropbox und
  OneDrive, wenn sie im Finder erscheinen, und mit Netzlaufwerken. Was nur online liegt, lädt dein Mac beim Öffnen.
- **Synology** und **QNAP**: Verbinde den Fotoordner im Finder über **Gehe zu**, **Mit Server verbinden** und füge ihn dann
  hinzu. Alben aus Synology Photos und QuMagie erscheinen nicht, nur Ordner.
- **iPhone und Kamera**: Per Kabel anschließen, entsperren und „Vertrauen“ antippen. Jeder Monat erscheint wie ein Album.
- **Lightroom und digiKam**: Öffnet einen Ordner, der auch dort liegt, und markiert aussortierte Fotos als abgelehnt.
- **PhotoPrism** (ab April 2024): Adresse und App-Passwort mit der Berechtigung „Voller Zugriff“.
- **Nextcloud** (ab 25, mit der App „Fotos“): Adresse eingeben und im Browser anmelden.
- **Piwigo** (ab 14): Adresse, Benutzername und Passwort. Aus Alben entfernen dürfen nur Administratoren.
- **LibrePhotos**: Adresse, Benutzername und Passwort. Gespeichert wird nur die Anmeldung, nicht das Passwort.
- **Lychee** (ab 7.1): Adresse und API-Token aus deinem Profil.

Außer Immich sind die Server bisher nur mit nachgespielten Servern geprüft, das iPhone nur mit einem
nachgespielten Gerät. Probiere sie zuerst mit einem Testalbum aus.

## So geht es

- **Serien**: Fotos, die kurz nacheinander entstanden sind und sich ähneln, bilden eine Serie. Der Balken oben hat für
  jede einen Strich: grün ist fertig, grau ist offen, der hohe ist die aktuelle. Zeigen gibt eine Vorschau, Klicken springt hin.
- **Vergleich**: Die Fotos stehen nach Punkten sortiert nebeneinander, immer vollständig. Ein Klick schaltet zwischen
  „Behalten“ (grüner Rand) und „Raus“ um. **Fertig, weiter** bestätigt die Serie.
- **Gesichter**: Zeigst du auf ein Gesicht, erscheint es groß. Das Pfeilsymbol öffnet das ganze Foto, dort vergrößert ein Klick.
- **Gemeinsam vergrößern**: Zieh auf dem Trackpad zwei Finger auseinander, oder klick mit rechts auf eine Stelle und wähle
  **Alle Fotos hier vergrößern**. Dann zeigen alle Fotos der Serie dieselbe Stelle, auf Gesichtern dieselbe Person. Ziehen
  verschiebt sie, Esc zeigt sie wieder ganz. Auch beim Blättern im großen Foto bleibt die Stelle. Abschalten lässt sich das
  unter **Einstellungen**, **Allgemein**.
- **Punkte**: Lächeln, offene Augen, Schärfe, gut getroffene Gesichter und Belichtung, je 0 bis 100. Der beste Wert der
  Serie ist blau. Das ist nur ein Vorschlag, die Gewichtung steht in den Einstellungen.
- **Ohne Vorschlag entscheiden**: Unter **Einstellungen**, **Bewertung** blendest du Vorschlag und Punkte aus. Die Fotos stehen
  dann in der Reihenfolge der Aufnahme, und was du nicht abwählst, bleibt.
- **Kopien**, etwa kleinere aus WhatsApp, erkennt die App und merkt sie für „Raus“ vor.
- **Geschützte Fotos** bleiben immer und haben einen dicken hellorangen Rand. Welche das sind, bestimmst du mit einem Text
  im Dateinamen, zum Beispiel deinem Nachnamen, unter **Einstellungen**, **Aussortieren**. Serien nur aus solchen Fotos
  erscheinen nicht.
- **Favoriten** aus der Fotos-App und aus Immich sind ebenso geschützt. Direkt vor dem Aussortieren prüft PhotoSort noch einmal,
  ob ein Herz dazugekommen ist. Abschalten lässt sich das unter **Einstellungen**, **Aussortieren**.
- **Schon geöffnete Alben** sind sofort wieder da. Was sich inzwischen geändert hat, holt die App im Hintergrund nach.
- **Große Alben** brauchen beim ersten Mal etwas Zeit. Den Fortschritt siehst du auch am Symbol im Dock, und ist das Album
  fertig, während du woanders bist, bekommst du eine Mitteilung.
- **Neue Fotos in einem fertigen Album**: Öffnest du ein Album wieder, das du schon ganz durchgesehen hast, landest du
  gleich bei den Serien mit neuen Fotos. Was du früher entschieden hast, ist violett statt grün. Mit ← oder einem Klick in
  den Balken gehst du dorthin zurück und kannst deine Auswahl ändern.
- **Entfernte Fotos** bleiben blass in ihrer Serie stehen. Klickst du eines an, ist es vorgemerkt, und oben rechts holt
  **Zurückholen** alle vorgemerkten wieder ins Album. Einzelne entfernte Fotos findest du in der Übersicht unter „Einzelfotos“.
- **Einzelfotos** blendest du oben in der Leiste mit **Einzelfotos** ein und aus, oder mit der Taste E.
- **Zurück zur letzten Stelle**: „Fertig, weiter“ überspringt fertige Serien. Mit ⌫ kommst du dorthin zurück, wo du vor dem
  Sprung warst, auch nach einem Klick in den Balken oder die Übersicht. Deine Auswahl bleibt dabei bestätigt. Mit ← gehst du
  immer genau eine Serie zurück.
- **Widerrufen** geht Schritt für Schritt mit ⌘Z, bis du ein anderes Album öffnest. Alle Tastenkürzel zeigt der i-Knopf.

## Gesichter tauschen

Mit Rechtsklick auf ein Foto und **Gesichter tauschen** zeigt PhotoSort für jede Person ihre Gesichter von den anderen Fotos der
Serie, auch von schon entfernten. Die besten stehen vorn, wählen kannst du jedes, auch eines mit geschlossenen Augen oder eines,
das PhotoSort weiter hinten einordnet. Hat jemand die Augen zu, steht am Foto **Augen zu? Prüfen**, und ein Gesicht mit offenen
Augen ist schon vorgewählt. Gerechnet wird auf deinem Mac, und erfunden wird nichts: Jedes Gesicht stammt aus einem deiner Fotos.

Links siehst du das ganze Foto, rechts groß das Gesicht, um das es geht. Mit der **Leertaste** schaltest du jederzeit zwischen
vorher und nachher um.

Ist der Kopf auf dem anderen Foto etwas anders gedreht oder geneigt, gleicht PhotoSort das aus, ebenso Licht, Schärfe und Rauschen.
Bei kleinen Unterschieden klappt das gut. Ist der Kopf weit zur Seite gedreht, sieh dir die Nase genau an oder nimm ein anderes
Gesicht. **Ganzes Gesicht** und **Nur Augen** legen fest, was getauscht wird. PhotoSort schlägt eines davon vor, du kannst es für
jede Person ändern. Bei **Nur Augen** bleiben Mund und Kinn, wie sie auf diesem Foto sind.

**Als neues Foto sichern** setzt das Bild aus den Originalen in voller Auflösung zusammen und legt es zusätzlich ins Album,
mit derselben Aufnahmezeit. Die Originale bleiben, wie sie sind. Das geht mit der Fotos-App, Immich, Ordnern, Synology und QNAP.

## Gesichter

Fährst du über ein Foto, sind die erkannten Gesichter umrandet, und das unter der Maus erscheint groß daneben.
PhotoSort sucht auch in vergrößerten Ausschnitten, damit kleine Gesichter nicht untergehen. Schmale oder lachende Augen gelten
erst als geschlossen, wenn vieles dafür spricht.

Unter **Einstellungen**, **Bewertung** kannst du **Gesichter farbig umranden** einschalten. Dann trägt jedes Gesicht im Foto einen
feinen Rand: Grün heißt Lächeln, offene Augen und gut getroffen, Gelb heißt offene Augen ohne Lächeln, Rot heißt Augen zu.
Leute im Hintergrund bekommen ihren Rand erst, wenn du über das Foto fährst. Gesichter, die nur du gezeigt hast, bleiben weiß.

- **Anderes Gesicht suchen** (Rechtsklick auf ein Gesicht): PhotoSort sucht dieselbe Person in der Serie und auf Fotos bis zwei
  Minuten davor und danach und zeigt alle Fassungen nach Rang. Das Ergebnis kommt als neues Foto ins Album. Vorgeschlagen werden
  nur Gesichter, die PhotoSort als dieselbe Person erkennt. Ist es sich nicht ganz sicher, steht das dabei.
- **Gesicht hier hinzufügen** (Rechtsklick auf eine andere Stelle): für Gesichter, die nicht erkannt wurden. PhotoSort sucht es
  gleich auf den anderen Fotos der Serie und zeigt es neben den Fotos. Wo es fehlt, zeigst du es dort mit Rechtsklick.
- Hinzugefügte Rahmen lassen sich mit Rechtsklick vergrößern, verkleinern und entfernen. Für die Punkte zählen sie nicht.

## Zeiträume

In der **Fotos-App** und in **Immich** stehen über den Alben die Zeiträume: letzter Monat, letzte 3, 6 und 12 Monate, dazu
**Eigener Zeitraum** mit zwei Daten. Sie zeigen alle Fotos aus dieser Zeit, egal ob sie in einem Album sind. Ausgeblendete und
archivierte Fotos fehlen. Die festen Zeiträume reichen immer bis heute und wandern mit.
Was du in einem Zeitraum mit „Fertig“ bestätigt hast, gilt auch in den anderen. Vorschaubilder, die schon da sind, werden nicht
noch einmal geladen. Lange Zeiträume können beim ersten Mal trotzdem dauern, vor allem wenn die Fotos nur in iCloud liegen.
Eigene Zeiträume nimmst du mit einem Rechtsklick wieder aus der Liste.

Weil es hier kein Album gibt, aus dem Fotos entfernt werden könnten, gilt eine eigene Einstellung: In der Fotos-App kommen
aussortierte Fotos nach einer Bestätigung in den Papierkorb. In Immich werden sie archiviert, Papierkorb und Löschen gehen auch.

## Aussortierte Fotos

Am Album ändert sich erst etwas, wenn du oben rechts auf den Knopf klickst. Betroffen sind nur Fotos aus Serien, die du mit
„Fertig“ bestätigt hast.

Beim Standard bleiben alle Fotos erhalten:

- **Fotos-App und Fotoserver**: Die Fotos verlassen nur das Album. In deiner Bibliothek bleiben sie. Bei **Piwigo**
  stehen Fotos ohne weiteres Album danach unter „Verwaiste Dateien“. Lösche sie dort nicht.
- **Ordner, Synology und QNAP**: Die Fotos kommen in den Unterordner „Aussortiert“.
  Was zum Foto gehört, geht mit: die RAW-Datei derselben Aufnahme, das Video eines Live Photos und Bearbeitungen (XMP und AAE).
  Das gilt auch für den Papierkorb und das Löschen. Ist nicht sicher, ob eine Datei dazugehört, bleibt sie liegen.
- **iPhone und Kamera**: Die behaltenen Fotos werden in einen Ordner auf dem Mac kopiert. Auf dem Gerät ändert sich nichts.
- **Lightroom und digiKam**: Sichere vorher deine Bearbeitungen in den Dateien. Danach holst du die Markierung mit
  „Metadaten aus Datei lesen“ herein, in digiKam mit „Metadaten aus Dateien neu einlesen“. HEIC und PNG gehen nicht.

Was der Knopf tut, legst du je Bildquelle unter **Einstellungen**, **Aussortieren** fest. PhotoSort fragt dann nicht jedes Mal,
nur vor dem Papierkorb und dem endgültigen Löschen. Statt des Standards geht:

- **Archivieren**: Immich und PhotoPrism. Der Schlüssel für Immich braucht dafür zusätzlich `asset.update`.
- **In den Papierkorb legen**: Fotos-App, Ordner, Synology, QNAP und Immich (`asset.delete`). Die Fotos verschwinden überall,
  nicht nur aus dem Album. Hat ein Netzlaufwerk oder dein Immich keinen Papierkorb, bleibt alles, wie es ist.
- **Endgültig löschen**: Ordner, Synology, QNAP und Immich (`asset.delete`). Das lässt sich nicht rückgängig machen.

Wie viel Platz dadurch frei wird, sagt PhotoSort vorher, wenn du **Frei werdenden Speicher anzeigen** einschaltest. Bei der
Fotos-App geht das ab macOS 27. Nennt eine Quelle keine Dateigrößen, fehlt die Angabe.

Einzelne Fotos holst du in ihrer Serie zurück. **Album**, **Entfernte Fotos zurückholen** macht das ganze letzte Entfernen
rückgängig, mehrmals auch die davor.
Fotos im Papierkorb holt PhotoSort nur bei Immich selbst zurück, sonst findest du sie im Papierkorb des Mac oder in der
Fotos-App unter „Zuletzt gelöscht“.

Manche Alben der Fotos-App lassen sich nicht ändern, etwa viele geteilte. Dort kannst du nur vergleichen.

## Drehen

Der Drehknopf unter dem Foto dreht es sofort, zuerst nur in PhotoSort. **Album**, **Liegende Fotos aufrichten** zeigt
alle Fotos, bei denen Gesichter auf der Seite liegen. **Drehung ins Original übernehmen** ändert danach die Originale:

- **Immich** merkt sich die Drehung als Bearbeitung, die Originaldatei bleibt.
- **Fotos-App**: Die Drehung gilt auf allen Geräten, „Zurück zum Original“ macht sie rückgängig. Live Photos gehen nur dort.
- **Ordner, Synology, QNAP und PhotoPrism**: Bei JPEG-Dateien ändert sich nur die Angabe zur Ausrichtung. Andere Formate
  bleiben unverändert.

Bei den übrigen Quellen gilt die Drehung nur in PhotoSort.

## Wo alles liegt

Einstellungen, Auswahl, Vorschaubilder und Sicherungen liegen in `~/Library/Application Support/PhotoSort`, als lesbare
Dateien. Passwörter und API-Schlüssel deiner Server liegen im Schlüsselbund des Mac.

Wie viel Platz das braucht, steht unter **Einstellungen**, **Allgemein**. Dort kannst du auch die Vorschaubilder löschen.
Deine Auswahl bleibt, und die Bilder lädt PhotoSort beim nächsten Öffnen neu. Die Bilder aussortierter Fotos bleiben dabei
liegen, damit du sie später noch zurückholen kannst. Gelöscht werden sie erst, wenn du die Quelle entfernst.

## Neue Versionen

Von selbst fragt PhotoSort nicht nach. Unter **Einstellungen**, **Allgemein** kannst du **Auf neue Versionen hinweisen**
einschalten. Dann fragt die App beim Start höchstens einmal am Tag bei GitHub nach und zeigt eine neue Version auf der
Startseite. Einzeln geht es im Menü **PhotoSort** mit **Nach neuer Version suchen**. Laden und installieren musst du sie selbst.

## Für Entwickler

Wie man die App baut und testet und wie der Code aufgebaut ist, steht in [CONTRIBUTING.md](../CONTRIBUTING.md) (Englisch).
