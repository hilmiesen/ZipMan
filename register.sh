#!/bin/zsh
# Kurulu ZipMan'in Finder eklentisini tek kopya olarak kaydeder ve başlatır. Dosya silmez.
# Sağ tuşta çift menü görünürse tek başına da çalıştırılabilir.
DST=/Applications/ZipMan.app; ID=com.zipman.app.finder
EXT=$DST/Contents/PlugIns/ZipManFinder.appex; BIN="^$EXT/Contents/MacOS/ZipManFinder"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
BUILD=${0:A:h}/build/ZipMan.app

registered() { pluginkit -m -v -A -D -p com.apple.FinderSync -i $ID; }
running() { pgrep -f $BIN | wc -l | tr -d ' '; }
waitfor() { for i in {1..20}; do eval "$1" && return 0; sleep 0.5; done; return 1; }

# Derleme klasöründeki kopya ikinci bir eklenti olarak görünmesin.
pluginkit -r $BUILD/Contents/PlugIns/ZipManFinder.appex 2>/dev/null
$LSREG -u $BUILD 2>/dev/null

$LSREG -f $DST
# lsregister eklentiyi de kaydeder. Ardından bir de "pluginkit -a" çalıştırılırsa Finder iki ayrı
# kayda bağlanır ve sağ tuşta çift menü çıkar; bu yüzden yalnızca kayıt yoksa kullanılır.
waitfor 'registered | grep -q "$EXT"' || pluginkit -a $EXT

# Sıra önemli: kapat, eski süreçlerin hepsini bitir, sonra aç.
pluginkit -e ignore -i $ID
sleep 2
pkill -f $BIN
waitfor '(( $(running) == 0 ))' || { echo "Eski eklenti süreçleri kapanmadı. Şunu çalıştırın: killall Finder" >&2; exit 1; }
sleep 1
pluginkit -e use -i $ID

# Kayıt yetmez; Finder'ın eklentiyi gerçekten başlattığını da doğrula.
waitfor '(( $(running) > 0 ))' || { echo "Eklenti başlamadı. Şunu çalıştırın: killall Finder" >&2; exit 1; }
sleep 3
copies=$(registered | grep -c "$ID")
echo "Sağ tuş menüsü etkin ve çalışıyor. (kayıt: $copies, süreç: $(running))"
if (( copies != 1 )); then echo "Uyarı: birden fazla kayıt var:" >&2; registered >&2; exit 1; fi
