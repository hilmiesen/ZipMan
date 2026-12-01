# Beklenen hash'leri 7zz'den bağımsız hesaplar: "dosya algoritma değer" satırları.
import hashlib
import zlib

M = 2**64 - 1


def blake2sp(d):  # 8 yapraklı ağaç, 64 baytlık şeritler
    leaf = [hashlib.blake2s(b"".join(d[o:o + 64] for o in range(i * 64, len(d), 512)), fanout=8, depth=2,
                            node_offset=i, node_depth=0, inner_size=32, last_node=i == 7).digest() for i in range(8)]
    return hashlib.blake2s(b"".join(leaf), fanout=8, depth=2, node_depth=1, inner_size=32, last_node=True).hexdigest()


def crc64(d):  # CRC-64/XZ
    t = []
    for i in range(256):
        c = i
        for _ in range(8):
            c = (c >> 1) ^ (0xC96C5795D7870F42 if c & 1 else 0)
        t.append(c)
    c = M
    for b in d:
        c = t[(c ^ b) & 255] ^ (c >> 8)
    return "%016x" % (c ^ M)


def xxh64(d):  # tohum 0
    P1, P2, P3, P4, P5 = 11400714785074694791, 14029467366897019727, 1609587929392839161, 9650029242287828579, 2870177450012600261
    rot = lambda x, r: ((x << r) | (x >> (64 - r))) & M
    rnd = lambda a, v: rot((a + v * P2) & M, 31) * P1 & M
    i = 0
    if len(d) >= 32:
        v = [(P1 + P2) & M, P2, 0, -P1 & M]
        while i + 32 <= len(d):
            for k in range(4):
                v[k] = rnd(v[k], int.from_bytes(d[i + 8 * k:i + 8 * k + 8], "little"))
            i += 32
        h = (rot(v[0], 1) + rot(v[1], 7) + rot(v[2], 12) + rot(v[3], 18)) & M
        for x in v:
            h = ((h ^ rnd(0, x)) * P1 + P4) & M
    else:
        h = P5
    h = (h + len(d)) & M
    while i + 8 <= len(d):
        h = (rot(h ^ rnd(0, int.from_bytes(d[i:i + 8], "little")), 27) * P1 + P4) & M
        i += 8
    if i + 4 <= len(d):
        h = (rot(h ^ (int.from_bytes(d[i:i + 4], "little") * P1 & M), 23) * P2 + P3) & M
        i += 4
    while i < len(d):
        h = rot(h ^ (d[i] * P5 & M), 11) * P1 & M
        i += 1
    h = (h ^ (h >> 33)) * P2 & M
    h = (h ^ (h >> 29)) * P3 & M
    return "%016x" % (h ^ (h >> 32))


for k, f in (("dolu", "hash ş*.bin"), ("bos", "bos.bin")):
    d = open(f, "rb").read()
    print(k, "CRC32", "%08x" % zlib.crc32(d))
    print(k, "CRC64", crc64(d))
    print(k, "XXH64", xxh64(d))
    for a in ("md5", "sha1", "sha256", "sha384", "sha512"):
        print(k, a.upper(), hashlib.new(a, d).hexdigest())
    print(k, "SHA3-256", hashlib.sha3_256(d).hexdigest())
    print(k, "BLAKE2sp", blake2sp(d))
