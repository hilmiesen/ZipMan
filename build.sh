#!/bin/zsh
# build/ZipMan.app üretir. Xcode gerekmez, Command Line Tools yeter.
set -e
cd "${0:A:h}"; source ./swiftc.sh
T=$(mktemp -d); trap 'rm -rf $T' EXIT
A=$T/ZipMan.app; X=$A/Contents/PlugIns/ZipManFinder.appex
mkdir -p $A/Contents/{MacOS,Helpers,Resources} $X/Contents/MacOS
zswiftc $T -O -target arm64-apple-macos13.0 -o $A/Contents/MacOS/ZipMan Sources/Core/*.swift Sources/App/*.swift
zswiftc $T -O -target arm64-apple-macos13.0 -parse-as-library -application-extension -module-name ZipManFinder \
  -Xlinker -e -Xlinker _NSExtensionMain -framework FinderSync -framework Cocoa -o $X/Contents/MacOS/ZipManFinder Sources/FinderExt/FinderSync.swift
cp Resources/App-Info.plist $A/Contents/Info.plist; cp Resources/Ext-Info.plist $X/Contents/Info.plist
cp vendor/7zz $A/Contents/Helpers/; cp vendor/7zip-License.txt LICENSE NOTICE Resources/ZipMan.icns $A/Contents/Resources/
xattr -cr $A
# Ad hoc imzada macOS uygulamayı yalnızca derleme özetiyle tanır; her derlemede izinler yeniden sorulur.
# Anahtarlıkta "ZipMan Local" adlı kod imzalama sertifikası varsa kimlik derlemeler arasında sabit kalır.
SIGN=-
if security find-identity -p codesigning | grep -q '"ZipMan Local"'; then SIGN="ZipMan Local"; fi
echo "İmza: $SIGN"
codesign -f -s "$SIGN" $A/Contents/Helpers/7zz
codesign -f -s "$SIGN" --entitlements Resources/Ext.entitlements $X
codesign -f -s "$SIGN" $A
codesign --verify --deep --strict $A
mkdir -p build; rm -rf build/ZipMan.app; ditto $A build/ZipMan.app
echo "Hazır: $PWD/build/ZipMan.app"
