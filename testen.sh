#!/bin/zsh
# Prüft alles mit künstlichen Fotos und nachgespielten Servern, in mehreren Prozessen nebeneinander.
# Beim Zusammensetzen laufen die Tests je Prozess nacheinander, weil sich Apples Bilderkennung sonst selbst blockiert.
cd "${0:a:h}"; o=$(mktemp -d)
swift build --build-tests > $o/bau 2>&1 || { grep error: $o/bau; rm -r $o; exit 1 }
bin=$(swift build --show-bin-path); h=$(xcrun --find swift); h=${h:h:h}/libexec/swift/pm/swiftpm-testing-helper; fw=$(xcode-select -p)/Platforms/MacOSX.platform/Developer
i=0; p=()
# Xcode 26 legt alle Tests in ein gemeinsames Paket, neuere Versionen eins je Ziel. Deshalb nennt jeder Filter sein Ziel.
starte() { i=$((i+1)); local t=$1; [[ -e $bin/$t.xctest ]] || t=PhotoSortPackageTests; DYLD_FRAMEWORK_PATH=$fw/Library/Frameworks DYLD_LIBRARY_PATH=$fw/usr/lib $h --test-bundle-path $bin/$t.xctest/Contents/MacOS/$t --testing-library swift-testing "${@:2}" > $o/$i 2>&1 & p+=($!) }
starte PhotoSortTests --filter '^PhotoSortTests\.' --skip "AugenTests|GesichterTests"
starte PhotoSortTests --filter '^PhotoSortTests\..*(AugenTests|GesichterTests)'
starte KombinierenTests --filter '^KombinierenTests\..*(alleAugenOffen|restUnveraendert|speichern)'
starte KombinierenTests --filter '^KombinierenTests\..*(gedreht|hand|einzelTausch|ausAndererSerie|wiederfinden|anDerKlickstelle)'
starte KombinierenTests --filter '^KombinierenTests\..*(kopfdrehung|seitenlicht|schaerfeUndRauschen|augenOderGesicht)'
starte KombinierenTests --filter '^KombinierenTests\..*(platzGetauscht|niemandAnderes|zuordnung|netzErkenntWieder|genauDiese)'
starte KombinierenTests --filter '^KombinierenTests\.' --skip "platzGetauscht|niemandAnderes|zuordnung|netzErkenntWieder|genauDiese|alleAugenOffen|restUnveraendert|speichern|gedreht|hand|einzelTausch|ausAndererSerie|wiederfinden|anDerKlickstelle|kopfdrehung|seitenlicht|schaerfeUndRauschen|augenOderGesicht"
( sleep ${ZEITLIMIT:-120}; kill $p ) &>/dev/null & wache=$!        # hängt etwas, ist nach zwei Minuten Schluss, auf langsamen Rechnern mit ZEITLIMIT später
r=0; for q in $p; do wait $q || r=1; done
kill $wache 2>/dev/null
for n in {1..$i}; do grep -E "✘|error:|skipped" $o/$n; grep -E "Test run with [1-9]" $o/$n || { echo "Lauf $n hat keine Tests ausgeführt"; tail -5 $o/$n; r=1 }; done
rm -r $o; exit $r
