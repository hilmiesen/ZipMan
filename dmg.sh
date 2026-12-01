#!/bin/zsh
# build/ZipMan.app'ten dist/ZipMan-<sürüm>.dmg ve SHA-256 dosyası üretir. Dosya silmez, var olanın üzerine yazmaz.
# Deneme için başka bir uygulama/hedef: APP=/yol/ZipMan.app OUT=/yol ./dmg.sh
set -e -o pipefail
cd "${0:A:h}"
plist() { /usr/libexec/PlistBuddy -c "Print $2" $1/Contents/Info.plist; }
SRC=${APP:-$PWD/build/ZipMan.app}; OUT=${OUT:-$PWD/dist}
[[ -d $SRC ]] || { echo "Önce ./build.sh çalıştırın." >&2; exit 1; }
V=$(plist $SRC CFBundleShortVersionString)

if [[ -z $APP ]]; then
  WANT=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/App-Info.plist)
  [[ $V == $WANT ]] || { echo "Derleme eski ($V, kaynak $WANT). Önce ./build.sh çalıştırın." >&2; exit 1; }
  [[ -z $(find Sources Resources vendor LICENSE NOTICE -type f -newer $SRC/Contents/MacOS/ZipMan) ]] || { echo "Kaynaklar derlemeden yeni. Önce ./build.sh çalıştırın." >&2; exit 1; }
fi
codesign --verify --deep --strict $SRC
# Kimlik her sürümde aynı kalmalı; ad hoc imzalı sürüm kullanıcıların izinlerini sıfırlar.
[[ $(codesign -dvv $SRC 2>&1) == *Authority=* ]] || { echo "Uygulama ad hoc imzalı; yayımlanmaz." >&2; exit 1; }
for f in LICENSE NOTICE 7zip-License.txt; do
  [[ -f $SRC/Contents/Resources/$f || -n $APP ]] || { echo "Uygulamada $f eksik." >&2; exit 1; }
done

DMG=$OUT/ZipMan-$V.dmg
[[ ! -e $DMG ]] || { echo "$DMG zaten var; üzerine yazılmadı." >&2; exit 1; }
mkdir -p $OUT
T=$(mktemp -d) # sistem geçici klasörü; macOS kendisi temizler
ditto $SRC $T/ZipMan/ZipMan.app
ln -s /Applications $T/ZipMan/Applications
cp LICENSE NOTICE vendor/7zip-License.txt $T/ZipMan/
cp "Resources/Read Me First.txt" $T/ZipMan/
hdiutil create -quiet -volname "ZipMan $V" -srcfolder $T/ZipMan -fs HFS+ -format UDZO $DMG
hdiutil verify -quiet $DMG
(cd $OUT && shasum -a 256 ${DMG:t} > ${DMG:t}.sha256 && cat ${DMG:t}.sha256)
echo "Hazır: $DMG ($(stat -f %z $DMG) bayt)"
