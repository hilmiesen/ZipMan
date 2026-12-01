# Paket parmak izini uygulamadan bağımsız hesaplar (Hash.swift'teki kuralın aynısı).
import hashlib
import os
import stat
import sys
import unicodedata
import zlib

root = sys.argv[1]
nfc = lambda s: unicodedata.normalize("NFC", s)
algos = {"CRC32": lambda b: "%08x" % zlib.crc32(b)}
for k, n in (("MD5", "md5"), ("SHA1", "sha1"), ("SHA256", "sha256"), ("SHA384", "sha384"), ("SHA512", "sha512"), ("SHA3-256", "sha3_256")):
    algos[k] = lambda b, n=n: hashlib.new(n, b).hexdigest()
files, links = [], []
for d, dirs, names in os.walk(root):
    for n in dirs + names:
        p = os.path.join(d, n)
        rel = nfc(os.path.relpath(p, root))
        st = os.lstat(p)
        if stat.S_ISLNK(st.st_mode):
            links.append((rel, os.readlink(p)))
        elif stat.S_ISREG(st.st_mode) and n != ".DS_Store":
            files.append((rel, "x" if st.st_mode & 0o100 else "-", open(p, "rb").read()))
for k, h in algos.items():
    m = "".join(f"{h(b)} {x} {p}\n" for p, x, b in sorted(files, key=lambda f: f[0]))
    m += "".join(f"link {p} -> {t}\n" for p, t in sorted(links))
    print(k, h(m.encode()))
