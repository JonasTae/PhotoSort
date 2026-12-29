#!/bin/zsh
# Baut PhotoSort.app.
#   --installieren  legt sie in den Ordner „Programme“
#   --paket         packt sie als DMG für ein Release
set -e
cd "${0:a:h}"
bau=(-c release --product PhotoSort)
swift build $bau
app=.build/PhotoSort.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build $bau --show-bin-path)/PhotoSort" "$app/Contents/MacOS/"
cp Bau/Info.plist "$app/Contents/"
cp LICENSE Bau/SFace.LICENSE "$app/Contents/Resources/"
xcrun coremlcompiler compile Bau/SFace.mlpackage "$app/Contents/Resources" >/dev/null   # erkennt, wer wer ist
# Je Sprache: Texte der Oberfläche, Texte für das System und die Anleitung
xcrun xcstringstool compile Bau/Localizable.xcstrings --output-directory "$app/Contents/Resources"
for s in en de; do cp Bau/$s.lproj/InfoPlist.strings "$app/Contents/Resources/$s.lproj/"; done
cp docs/manual.md "$app/Contents/Resources/en.lproj/manual.md"
cp docs/manual.de.md "$app/Contents/Resources/de.lproj/manual.md"
# Vollständige Pfade, weil actool als Dienst weiterläuft und relative im Ordner eines früheren Aufrufs suchen kann
xcrun actool "$PWD/Bau/PhotoSort.icon" --compile "$PWD/$app/Contents/Resources" --app-icon PhotoSort --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist "$PWD/.build/icon.plist" --errors --output-format human-readable-text >/dev/null
if [[ "$1" == "--paket" ]]; then
  codesign --force --options runtime --entitlements Bau/Rechte.plist --sign - "$app"
  dmg=".build/PhotoSort-$(plutil -extract CFBundleShortVersionString raw Bau/Info.plist).dmg"
  Bau/dmg.sh "$app" "$dmg"
  echo "Fertig: ${dmg:a}"; shasum -a 256 "$dmg"
  exit
fi
# Mit einem eigenen Entwicklerzertifikat bleibt die Erlaubnis für die Fotos-App auch nach dem nächsten Bauen gültig
wer=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)
codesign --force --options runtime --entitlements Bau/Rechte.plist --sign "${wer:--}" "$app"
if [[ "$1" == "--installieren" ]]; then
  ziel="/Applications/PhotoSort.app"
  rm -rf "$ziel"; ditto "$app" "$ziel"; echo "Installiert: $ziel"
else echo "Fertig: ${app:a}"; fi
