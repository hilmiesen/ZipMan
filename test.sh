#!/bin/zsh
# Motor testleri: örnek arşivleri geçici klasörde üretir.
set -e
cd "${0:A:h}"; R=$PWD; Z=$PWD/vendor/7zz; T=$(mktemp -d) # sistem geçici klasörü; macOS kendisi temizler
source ./swiftc.sh; zswiftc $T -o $T/runner Sources/Core/*.swift Tests/main.swift
W=$T/w; mkdir -p "$W/src/alt klasör" $W/victim; cd $W; export LC_ALL=en_US.UTF-8
echo merhaba > src/şğü.txt; head -c 300000 /dev/urandom > "src/alt klasör/r.bin"
echo 1 > 'src/a = b.txt'; echo 1 > 'src/w*.txt'; echo 1 > src/wx.txt
echo 1 > src/@at.txt; echo 1 > src/-dash.txt; echo 1 > 'src/ space12.txt'
$Z a -bso0 n.7z src; $Z a -bso0 h.7z src -mhe=on -psecret; $Z a -bso0 e.zip src -psecret -mem=AES256; $Z a -bso0 u.7z src -mhe=on -pşifreğ
$Z a -bso0 q.zip src; xattr -w com.apple.quarantine '0081;00000000;Test;' q.zip
tar czf t.tar.gz src; cp t.tar.gz t.tgz; tar cjf t.tar.bz2 src; tar cJf t.tar.xz src
gzip -c src/şğü.txt > single.txt.gz; bzip2 -c src/şğü.txt > s.txt.bz2; $Z a -bso0 s.txt.xz src/şğü.txt
mkdir pkg; head -c 5000 /dev/urandom > pkg/r.bin; ln -s r.bin pkg/link; echo hi > pkg/run.sh; chmod +x pkg/run.sh; touch pkg/.DS_Store
echo 1 > 'src/q"t.txt'
mkdir pkg2; cp pkg/r.bin pkg2/
echo notzip > broken.zip
python3 -I - <<'P'
import zipfile, tarfile, io, os
z=zipfile.ZipFile('implicit.zip','w'); z.writestr('a/b/c.txt','1'); z.close()
z=zipfile.ZipFile('slip.zip','w'); z.writestr('../evil.txt','1'); z.writestr('ok.txt','1'); z.close()
t=tarfile.open('symlink.tar','w'); i=tarfile.TarInfo('l'); i.type=tarfile.SYMTYPE; i.linkname=os.path.abspath('victim'); t.addfile(i)
i=tarfile.TarInfo('l/pwn.txt'); i.size=1; t.addfile(i,io.BytesIO(b'1')); t.close()
P
head -c 300000 /dev/urandom > 'hash ş*.bin'; echo x > 'hash şx.bin'; : > bos.bin
mkdir -p hashdir/alt bosdir; echo 1 > hashdir/ğ.txt; echo 2 > hashdir/alt/b.txt; touch hashdir/.DS_Store; ln -s ğ.txt hashdir/link
python3 -I $R/Tests/hashes.py > hashes.txt
cp e.zip okunmaz.zip; chmod 000 okunmaz.zip
B='Bir ş.app/Contents'; mkdir -p $B/MacOS $B/Resources/tr.lproj $B/Frameworks/F.framework/Versions/A
echo run > $B/MacOS/run; chmod 755 $B/MacOS/run; : > $B/Resources/bos; echo a > "$B/Resources/tr.lproj/ğ  iki boşluk.txt"; echo 1 > "$B/Resources/12  34"
printf 'nl' > $B/Resources/$'satır\nsonu.txt'; echo 2 > $B/Resources/satır_sonu.txt; echo 3 > $B/Resources/satır?sonu.txt; head -c 100000 /dev/urandom > $B/Frameworks/F.framework/Versions/A/F; touch $B/.DS_Store
ln -s A $B/Frameworks/F.framework/Versions/Current; ln -s Versions/Current/F $B/Frameworks/F.framework/F
python3 -I $R/Tests/apphash.py 'Bir ş.app' > apphash.txt
$T/runner $Z $W
