#!/bin/zsh
# Packt eine App als DMG, daneben eine Verknüpfung zum Ordner „Programme“: dmg.sh <App> <DMG>
set -e
d=$(mktemp -d); trap 'rm -r "$d"' EXIT
ditto "$1" "$d/PhotoSort.app"
ln -s /Applications "$d/Applications"
cp "${0:a:h}/dmg.layout" "$d/.DS_Store"      # Fenstergröße und Lage der beiden Symbole
rm -f "$2"
hdiutil create -quiet -volname PhotoSort -srcfolder "$d" -fs HFS+ -format ULMO "$2"
