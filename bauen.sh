#!/bin/zsh
# Baut PhotoSort.app.
#   --installieren  legt sie in den Ordner „Programme“
#   --paket         packt sie als ZIP für ein Release, für Apple-Chips und Intel
set -e
cd "${0:a:h}"
bau=(-c release --product PhotoSort)
[[ "$1" == "--paket" ]] && bau+=(--arch arm64 --arch x86_64)
swift build $bau
app=.build/PhotoSort.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build $bau --show-bin-path)/PhotoSort" "$app/Contents/MacOS/"
cp Bau/Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
# Je Sprache: Texte der Oberfläche, Texte für das System und die Anleitung
xcrun xcstringstool compile Bau/Localizable.xcstrings --output-directory "$app/Contents/Resources"
for s in en de; do cp Bau/$s.lproj/InfoPlist.strings "$app/Contents/Resources/$s.lproj/"; done
cp docs/manual.md "$app/Contents/Resources/en.lproj/manual.md"
cp docs/manual.de.md "$app/Contents/Resources/de.lproj/manual.md"
xcrun actool Bau/PhotoSort.icon --compile "$app/Contents/Resources" --app-icon PhotoSort --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist .build/icon.plist --errors --output-format human-readable-text >/dev/null
zertifikat() { security find-identity -v -p codesigning | sed -n "s/.*\"\($1: .*\)\"/\1/p" | head -1 }
if [[ "$1" == "--paket" ]]; then
  # Mit einer Developer ID wird das Paket bei Apple beglaubigt, sonst muss man die App beim ersten Start selbst freigeben.
  # Einmal vorher: xcrun notarytool store-credentials PhotoSort
  wer=$(zertifikat "Developer ID Application")
  zip=".build/PhotoSort-$(plutil -extract CFBundleShortVersionString raw Bau/Info.plist).zip"
  if [[ -n "$wer" ]]; then
    codesign --force --timestamp --options runtime --entitlements Bau/Rechte.plist --sign "$wer" "$app"
    ditto -c -k --keepParent "$app" "$zip"
    xcrun notarytool submit "$zip" --keychain-profile PhotoSort --wait
    xcrun stapler staple "$app"
  else
    codesign --force --options runtime --entitlements Bau/Rechte.plist --sign - "$app"
    echo "Keine Developer ID gefunden, das Paket ist nicht beglaubigt."
  fi
  rm -f "$zip"; ditto -c -k --keepParent "$app" "$zip"
  echo "Fertig: ${zip:a}"; shasum -a 256 "$zip"
  exit
fi
# Mit einem eigenen Entwicklerzertifikat bleibt die Erlaubnis für die Fotos-App auch nach dem nächsten Bauen gültig
wer=$(zertifikat "Apple Development")
codesign --force --options runtime --entitlements Bau/Rechte.plist --sign "${wer:--}" "$app"
if [[ "$1" == "--installieren" ]]; then
  ziel="/Applications/PhotoSort.app"
  rm -rf "$ziel"; ditto "$app" "$ziel"; echo "Installiert: $ziel"
else echo "Fertig: ${app:a}"; fi
