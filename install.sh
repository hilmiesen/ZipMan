#!/bin/zsh
# ZipMan'i /Applications'a kurar ve Finder sağ tuş menüsünü etkinleştirir.
# Sistem Ayarları'na girmek gerekmez. Yeniden çalıştırmak güvenlidir.
set -e
cd "${0:A:h}"
SRC=$PWD/build/ZipMan.app; DST=/Applications/ZipMan.app; ID=com.zipman.app.finder
EXT=Contents/PlugIns/ZipManFinder.appex
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Derleme yoksa ya da kaynaklar daha yeniyse derle.
if [[ ! -d $SRC ]] || [[ -n $(find Sources Resources vendor LICENSE NOTICE build.sh swiftc.sh -type f -newer $SRC/$EXT/Contents/MacOS/ZipManFinder) ]]; then ./build.sh
# Sertifika sonradan oluşturulduysa ad hoc derlemeyi onunla yenile.
elif security find-identity -p codesigning | grep -q '"ZipMan Local"' && codesign -dv $SRC 2>&1 | grep -q 'Signature=adhoc'; then ./build.sh; fi

if ! diff -rq $SRC $DST >/dev/null 2>&1; then
  if [[ -e $DST && $(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' $DST/Contents/Info.plist 2>/dev/null) != com.zipman.app ]]; then
    echo "$DST başka bir uygulama; dokunulmadı." >&2; exit 1; fi
  # Açık pencerede arşive yazılmamış değişiklik olabilir; zorla kapatma.
  if pgrep -qf "^$DST/Contents/MacOS/ZipMan"; then echo "ZipMan açık. ⌘Q ile kapatıp yeniden çalıştırın." >&2; exit 1; fi
  # Önce yanına kopyala, sonra değiştir: kopyalama yarım kalırsa eski sürüm durur.
  NEW=/Applications/.ZipMan-new.app; rm -rf $NEW; ditto $SRC $NEW; rm -rf $DST; mv $NEW $DST
  echo "Kuruldu: $DST"
fi

./register.sh
