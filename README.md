<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>
<h1 align="center">PhotoSort</h1>
<p align="center">Compare similar photos on your Mac and keep the best ones.</p>
<p align="center">English | <a href="README.de.md">Deutsch</a></p>

![Three similar group photos side by side, each with points for smile, eyes and sharpness](docs/images/compare-en.png)

You take ten pictures of the same moment, and years later all ten are still in your library. PhotoSort puts similiar photos
next to each other and suggests which one to keep. You decide, and nothing leaves an album untill you say so.

**PhotoSort works entirely on your Mac.** Finding similar photos, recognizing faces and rating them all happens locally, on Apple
silicon with the Neural Engine. There is no cloud service behind it, no account and no tracking. If you connect your own photo
server, the app talks to that server and to nobody else. Only if you ask for it does it look up the latest version on GitHub.

## Download

Get the latest version from the [Releases](https://github.com/JonasTae/PhotoSort/releases) page, open the DMG and drag
PhotoSort into your Applications folder. You need macOS 26 or later and a Mac with Apple silicon (M1 or newer).

The app is signed and notarized by Apple. The first time you open it, macOS only asks whether you really want to open an app
from the internet. You can also [build it yourself](#building).

What is new in each version is in the [changelog](CHANGELOG.md).

## What it does

Photos taken within a short time that look alike are grouped into a series. Every photo gets points for smiling faces,
open eyes, sharpness and exposure, and the one with the most points is preselected. You can change how much each of these counts.

If somebody blinked in the best shot, you can swap in their face from another photo of the same series. The result is saved as a new
photo and the originals are not touched. No generated faces, every one comes from a picture you took.

Rejected photos are not deleted by default. They only leave the album, or move to a seperate folder, and you can bring them back
later. Archiving and deleting are there too if you want them.

Everything is analyzed with Apple's Vision framework, which is part of macOS. Settings and previews are stored in plain files on
your Mac, passwords and API keys in the keychain.

![All series of an album with the number of photos and the time](docs/images/overview-en.png)

## Where your photos can be

- Photos app, including iCloud Photos
- Folders, including network drives and cloud folders such as iCloud Drive or Dropbox
- iPhone, iPad and cameras connected by cable
- Synology and QNAP
- Immich, PhotoPrism, Nextcloud, Piwigo, LibrePhotos and Lychee
- Folders you also use in Lightroom Classic or digiKam

I use it with Immich. The other servers and the iPhone import have so far only been tested against simulated ones, so
please try them with a test album first and [tell me](https://github.com/JonasTae/PhotoSort/issues) wich problems you run into.

PhotoSort is available in English and German. It follows the language of your Mac, and you can change that in Settings.
The [manual](docs/manual.md) explains everything in detail and is also built into the app under Help.

## Made with AI

Much of PhotoSort was programmed with agentic AI tools such as Claude Code. I decide what the app does and how it should work, and
I use it for my own photos. The code is open, so you can check for yourself what it does.

## Building

You need Xcode 26 or later. There are no other dependencies.

```bash
git clone https://github.com/JonasTae/PhotoSort.git
cd PhotoSort
./bauen.sh --installieren
```

This builds the app and puts it into your Applications folder. Without `--installieren` it stays in `.build`.

## Contributing

Bug reports, translations and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) describes how the code is organized
and how to run the tests. The code is written in German, but you are free to use English for issues and definately for pull requests.

## License

[GPL 3.0](LICENSE)

To tell people apart when swapping faces, PhotoSort includes the model
[SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) from the OpenCV Model Zoo, licensed under
[Apache 2.0](Bau/SFace.LICENSE). It was converted to Core ML and its weights were reduced to 8 bits.
