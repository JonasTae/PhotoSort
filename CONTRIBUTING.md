# Contributing

Issues and pull requests are welcome, in English or German.

For anything bigger than a bug fix, please open an issue first so we can talk about it before you put time into it.

## Building and testing

You need macOS 26, Xcode 26 or later and a Mac with Apple silicon.

```bash
./bauen.sh     # builds .build/PhotoSort.app
./testen.sh    # runs all tests, takes a minute or two
```

The tests draw their own photos, compute their own faces and simulate every photo server. They never touch real albums, and
they do not need any logins. Please keep it that way: no real photos, server addresses or keys in the repository.

To try something out without touching your own settings, start the app with a different data folder:

```bash
PHOTOSORT_ORDNER=/tmp/photosort .build/PhotoSort.app/Contents/MacOS/PhotoSort
```

## Where things are

| Folder | Content |
| --- | --- |
| `Sources/PhotoSort/Ansichten` | user interface (SwiftUI) |
| `Sources/PhotoSort/Kern` | rating, series, saving; `Modell.swift` holds the state of the app |
| `Sources/PhotoSort/Quellen` | one file per photo source |
| `Sources/Kombinieren` | puts a face from one photo into another |
| `Tests` | tests and drawn test images |
| `Bau` | icon, Info.plist and translations |

Names and comments in the code are German. New code should follow that, but do not let it stop you, I can help with the names.

## Translations

The German text in the code is the key, and `Bau/Localizable.xcstrings` holds the translations. You can edit that file in Xcode.
After changing texts in the code, run `./uebersetzen.sh` to update the list. A test fails if an English text is missing.

Texts inside SwiftUI views are translated by SwiftUI. Everything else needs `L("…")`.

For a new language, also add `Bau/<language>.lproj/InfoPlist.strings` and a manual in `docs`, and list the language in
`Bau/Info.plist`, `bauen.sh` and `Sprachwahl` in `Sources/PhotoSort/Kern/Sprache.swift`.

## License

By contributing you agree that your work is published under the [GPL 3.0](LICENSE).
