#!/bin/zsh
# Gleicht Bau/Localizable.xcstrings mit den Texten im Code ab. Danach dort die neuen Texte übersetzen, zum Beispiel in Xcode.
set -e
cd "${0:a:h}"
bau=.build/texte
swift build -c release --product PhotoSort --scratch-path $bau -Xswiftc -emit-localized-strings
dateien=($bau/**/*.stringsdata(N))
(( $#dateien )) || { echo "Keine Texte gefunden."; exit 1 }
xcrun xcstringstool sync Bau/Localizable.xcstrings ${dateien/#/--stringsdata=}
echo "Abgeglichen: $#dateien Dateien"
