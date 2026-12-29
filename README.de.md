<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>
<h1 align="center">PhotoSort</h1>
<p align="center">Ähnliche Fotos am Mac vergleichen und die schönsten behalten.</p>
<p align="center"><a href="README.md">English</a> | Deutsch</p>

![Ähnliche Gruppenfotos nebeneinander, jeweils mit Punkten für Lächeln, Augen und Schärfe](docs/images/compare-de.png)

Von einem Moment macht man zehn Fotos, und Jahre später liegen immer noch alle zehn in der Mediathek. PhotoSort stellt
ähnliche Fotos nebeneinander und schlägt vor, welches bleiben soll. Du entscheidest, und vorher verlässt kein Foto ein Album.

**PhotoSort arbeitet komplett auf deinem Mac.** Ähnliche Fotos finden, Gesichter erkennen und bewerten, das alles passiert lokal,
auf den M-Chips mit der Neural Engine. Dahinter steckt kein Cloud-Dienst, es gibt kein Konto und keine Statistik. Bindest du
deinen eigenen Fotoserver ein, spricht die App nur mit diesem und mit niemandem sonst.
Nur wenn du es möchtest, fragt sie bei GitHub nach der neuesten Version.

## Download

Die aktuelle Version liegt unter [Releases](https://github.com/JonasTae/PhotoSort/releases). DMG öffnen und PhotoSort
in den Ordner „Programme“ ziehen. Nötig sind macOS 26 oder neuer und ein Mac mit Apple-Chip (M1 oder neuer).

Die App ist signiert und von Apple beglaubigt. Beim ersten Öffnen fragt macOS nur, ob du eine App aus dem Internet wirklich
öffnen möchtest. Du kannst sie auch [selbst bauen](#selbst-bauen).

Was in jeder Version neu ist, steht im [Changelog](CHANGELOG.md) (auf Englisch).

## Was die App macht

Fotos, die kurz nacheinander entstanden sind und sich ähneln, kommen in eine Serie. Jedes Foto bekommt Punkte für Lächeln,
offene Augen, Schärfe und Belichtung, und das mit den meisten Punkten ist vorausgewählt. Wie viel was zählt, kannst du ändern.

Hat auf dem besten Foto jemand geblinzelt, kannst du das Gesicht aus einem anderen Foto derselben Serie einsetzen. Das
Ergebnis kommt als neues Foto dazu, die Originale bleiben unverändert. Künstlich erzeugte Gesichter gibt es nicht, jedes stammt
aus einem deiner Fotos.

Aussortierte Fotos werden normalerweise nicht gelöscht. Sie verlassen nur das Album oder kommen in einen eigenen Ordner, und du
kannst sie später zurückholen. Archivieren und Löschen gehen auch, wenn du das willst.

Die Bilderkennung kommt von Apple und ist Teil von macOS. Einstellungen und Vorschaubilder liegen als lesbare Dateien auf deinem
Mac, Passwörter und API-Schlüssel im Schlüsselbund.

![Alle Serien eines Albums mit Anzahl der Fotos und Uhrzeit](docs/images/overview-de.png)

## Wo deine Fotos liegen können

- Fotos-App, auch mit iCloud-Fotos
- Ordner, auch Netzlaufwerke und Cloud-Ordner wie iCloud Drive oder Dropbox
- iPhone, iPad und Kameras per Kabel
- Synology und QNAP
- Immich, PhotoPrism, Nextcloud, Piwigo, LibrePhotos und Lychee
- Ordner, die du auch in Lightroom Classic oder digiKam benutzt

Ich selbst nutze Immich. Die anderen Server und das iPhone sind bisher nur mit nachgespielten Geräten und Servern getestet.
Probiere sie deshalb zuerst mit einem Testalbum aus und [schreib mir](https://github.com/JonasTae/PhotoSort/issues), wenn etwas nicht klappt.

PhotoSort gibt es auf Deutsch und Englisch. Die App richtet sich nach der Sprache deines Mac, in den Einstellungen kannst du sie
ändern. Die [Anleitung](docs/manual.de.md) erklärt alles genau und steckt auch in der App unter „Hilfe“.

## Mit KI programmiert

PhotoSort ist zu großen Teilen mit agentischen KI-Werkzeugen wie Claude Code programmiert. Was die App kann und wie sie sich
bedient, entscheide ich, und ich nutze sie für meine eigenen Fotos. Der Code ist offen, du kannst also selbst nachsehen, was er tut.

## Selbst bauen

Nötig ist Xcode 26 oder neuer, sonst nichts.

```bash
git clone https://github.com/JonasTae/PhotoSort.git
cd PhotoSort
./bauen.sh --installieren
```

Das baut die App und legt sie in den Ordner „Programme“. Ohne `--installieren` bleibt sie in `.build`.

## Mitmachen

Fehlermeldungen, Übersetzungen und Pull Requests sind willkommen, auch auf Deutsch. In [CONTRIBUTING.md](CONTRIBUTING.md)
steht, wie der Code aufgebaut ist und wie die Tests laufen.

## Lizenz

[GPL 3.0](LICENSE)

Damit PhotoSort beim Tauschen von Gesichtern weiß, wer wer ist, liegt das Modell
[SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) aus dem OpenCV Model Zoo bei. Es steht unter
[Apache 2.0](Bau/SFace.LICENSE), wurde nach Core ML umgewandelt und auf 8 Bit verkleinert.
