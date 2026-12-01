import Foundation
import CryptoKit
Engine.binary = URL(fileURLWithPath: CommandLine.arguments[1])
let d = URL(fileURLWithPath: CommandLine.arguments[2]); let fm = FileManager.default
var bad = 0
func check(_ n: String, _ c: Bool) { print(c ? "✓" : "✗ BAŞARISIZ:", n); if !c { bad += 1 } }
func fails(_ f: () throws -> Void) -> String { do { try f(); return "ok" } catch { return "\(error)" } }
func A(_ n: String, _ p: String? = nil) throws -> Archive { try Archive(d.appendingPathComponent(n), password: p) }
func has(_ p: String) -> Bool { fm.fileExists(atPath: d.path + "/" + p) }
func out(_ n: String) -> URL { d.appendingPathComponent(n) }
let keep: (String) -> Archive.Conflict = { _ in .keepBoth }
do {
    let n = try A("n.7z"); let src = n.root.dir("src")!
    check("7z ağaç", src.children.count == 8 && src.dir("alt klasör") != nil)
    check("klasör boyutu", src.dir("alt klasör")!.size == 300000)
    check("ad içinde ' = '", src.children.contains { $0.name == "a = b.txt" })
    check("tip", n.type == "7z")
    try n.extract(["src/şğü.txt", "src/alt klasör"], base: "src", to: out("o1"), onConflict: keep)
    check("seçili çıkarma, göreli yol", has("o1/şğü.txt") && has("o1/alt klasör/r.bin") && !has("o1/a = b.txt") && !has("o1/src"))
    check("içerik aynı", fm.contentsEqual(atPath: d.path + "/o1/alt klasör/r.bin", andPath: d.path + "/src/alt klasör/r.bin"))
    try n.extract(["src/w*.txt"], base: "src", to: out("o2"), onConflict: keep)
    check("* joker sayılmaz", has("o2/w*.txt") && !has("o2/wx.txt"))
    for f in n.root.dir("src")!.children where f.name.hasPrefix("@") || f.name.hasPrefix("-") || f.name.hasPrefix(" ") {
        let o = "o-" + String(f.name.count); try n.extract([f.path], base: "src", to: out(o), onConflict: keep)
        check("özel ad [\(f.name)]", has(o + "/" + f.name)) }
    try n.extract(["src/şğü.txt"], base: "src", to: out("o1"), onConflict: keep); check("ikisini de tut", has("o1/şğü 2.txt"))
    try "eski".write(to: out("o1/şğü.txt"), atomically: true, encoding: .utf8)
    try n.extract(["src/şğü.txt"], base: "src", to: out("o1"), onConflict: { _ in .skip })
    check("atla", try String(contentsOf: out("o1/şğü.txt"), encoding: .utf8) == "eski")
    try n.extract(["src/şğü.txt"], base: "src", to: out("o1"), onConflict: { _ in .replace })
    check("değiştir", try String(contentsOf: out("o1/şğü.txt"), encoding: .utf8) == "merhaba\n")
    check("gizli başlık: parola ister", fails { _ = try A("h.7z") } == "passwordRequired")
    check("gizli başlık: yanlış", fails { _ = try A("h.7z", "x") } == "wrongPassword")
    check("gizli başlık: doğru", try A("h.7z", "secret").fileCount == n.fileCount)
    let e = try A("e.zip")
    check("zip şifresiz listelenir", e.root.dir("src")!.children.contains { $0.encrypted })
    check("zip parola ister", fails { try e.extract(to: out("o3"), onConflict: keep) } == "passwordRequired")
    e.password = "bad"; check("zip yanlış parola", fails { try e.extract(to: out("o3"), onConflict: keep) } == "wrongPassword")
    check("hata kalıntı bırakmaz", !has("o3"))
    e.password = "secret"; try e.extract(to: out("o3"), onConflict: keep); check("zip doğru parola", has("o3/src/şğü.txt")); try e.test(job: Job())
    let u = try A("u.7z", "şifreğ"); check("Türkçe parola", fails { try u.test(job: Job()) } == "ok")
    for t in ["t.tar.gz", "t.tgz", "t.tar.bz2", "t.tar.xz"] {
        let a = try A(t); check("\(t) tek adımda", a.root.dir("src") != nil && a.type.hasPrefix("tar")) }
    for t in ["single.txt.gz", "s.txt.xz", "s.txt.bz2"] { check("\(t) listelenir", try A(t).fileCount == 1) }
    check("örtük klasör", try A("implicit.zip").root.dir("a")?.dir("b")?.children.count == 1)
    try A("slip.zip").extract(to: out("slipout/in"), onConflict: keep)
    check("zip-slip engellendi", !has("slipout/evil.txt") && !has("evil.txt"))
    _ = fails { try A("symlink.tar").extract(to: out("symout"), onConflict: keep) }; check("symlink kaçışı engellendi", !has("victim/pwn.txt"))
    try A("q.zip").extract(to: out("qo"), onConflict: keep)
    check("karantina taşındı", getxattr(d.path + "/qo/src/şğü.txt", "com.apple.quarantine", nil, 0, 0, 0) > 0)
    check("arşiv olmayan dosyada anlaşılır hata", fails { _ = try A("broken.zip") }.contains("not a supported archive"))
    check("msi/exe dışı uzantı da açılır", try { try fm.copyItem(at: out("e.zip"), to: out("x.exe")); return try A("x.exe").type == "zip" }())
    check("bozuk arşiv hata verir", fails { _ = try A("broken.zip") }.hasPrefix("failed"))
    let j = Job(); j.cancel(); check("iptal", fails { try n.extract(to: out("o9"), job: j, onConflict: keep) } == "cancelled" && !has("o9"))
    check("arşiv kökü", Archive.stem(out("x.tar.gz")) == "x")
    // Sıkıştırma
    let items = [out("src/şğü.txt"), out("src/-dash.txt"), out("src/w*.txt"), out("src/q\"t.txt"), out("pkg")]
    for f in CompressOptions.Format.allCases {
        var o = CompressOptions(); o.format = f
        let u = try Compressor.run(items, name: "ç-" + f.rawValue, in: d, o)
        let a = try Archive(u, password: nil); let dst = out("c-" + f.rawValue); try a.extract(to: dst, onConflict: keep)
        check("\(f.rawValue) gidiş-dönüş", a.fileCount == 7 && fm.contentsEqual(atPath: dst.path + "/pkg/r.bin", andPath: d.path + "/pkg/r.bin") && has("c-\(f.rawValue)/şğü.txt") && has("c-\(f.rawValue)/w*.txt") && has("c-\(f.rawValue)/q\"t.txt"))
        check("\(f.rawValue) sembolik bağ", (try? fm.destinationOfSymbolicLink(atPath: dst.path + "/pkg/link")) == "r.bin")
        check("\(f.rawValue) çalıştırma izni", fm.isExecutableFile(atPath: dst.path + "/pkg/run.sh"))
        check("\(f.rawValue) .DS_Store yok", !has("c-\(f.rawValue)/pkg/.DS_Store"))
        if f == .sevenZ { try a.extract(["q\"t.txt"], to: out("cq"), onConflict: keep); check("tırnaklı ad seçili çıkar", has("cq/q\"t.txt") && !has("cq/pkg")) }
    }
    for f in [CompressOptions.Format.sevenZ, .zip] {
        var o = CompressOptions(); o.format = f; o.password = f == .zip ? "gizli 1" : "gizliş 1"; o.hideNames = true
        let u = try Compressor.run(items, name: "pw", in: d, o)
        check("\(f.rawValue) yanlış parola", fails { try Archive(u, password: "x").test(job: Job()) } == "wrongPassword")
        check("\(f.rawValue) doğru parola", fails { try Archive(u, password: o.password).test(job: Job()) } == "ok")
        if f == .sevenZ { check("adlar gizli", fails { _ = try Archive(u, password: nil) } == "passwordRequired") }
        else { check("AES-256", try Archive(u, password: nil).root.children.contains { $0.method.contains("AES-256") }) }
    }
    var zo = CompressOptions(); zo.format = .zip; zo.password = "ş"
    check("zip Türkçe parola açık hata", fails { try Compressor.run(items, name: "zz", in: d, zo) }.contains("ASCII"))
    try fm.createDirectory(at: out("nfd"), withIntermediateDirectories: true)
    let nfd = "ığüşöç.txt".decomposedStringWithCanonicalMapping, nfc = "çğ.txt".precomposedStringWithCanonicalMapping
    for n in [nfd, nfc] { let h = fopen(d.path + "/nfd/" + n, "w"); fclose(h) }
    let nu = try Compressor.run([out("nfd/" + nfd.precomposedStringWithCanonicalMapping), out("nfd/" + nfc.decomposedStringWithCanonicalMapping)], name: "n", in: d, CompressOptions())
    check("NFC/NFD adlar", try Archive(nu, password: nil).fileCount == 2)
    var v = CompressOptions(); v.volume = "100k"; v.level = 0
    let v1 = try Compressor.run([out("src")], name: "parça", in: d, v)
    check("parçalı", v1.lastPathComponent == "parça.7z.001" && has("parça.7z.003") && (fails { try Archive(v1, password: nil).test(job: Job()) }) == "ok")
    let z2 = try Compressor.run(items, name: "pw", in: d, CompressOptions()); check("üzerine yazmaz", z2.lastPathComponent == "pw 2.7z")
    check("okunamayan dosyada hata", fails { try Compressor.run([out("src"), out("yok.txt")], name: "eksik", in: d, CompressOptions()) } != "ok" && !has("eksik.7z"))
    chmod(d.path + "/pkg/run.sh", 0)
    check("izinsiz dosyada hata", fails { try Compressor.run([out("pkg")], name: "izinsiz", in: d, CompressOptions()) } != "ok" && !has("izinsiz.7z"))
    check("ara klasör kalmadı", try !fm.contentsOfDirectory(atPath: d.path).contains { $0.hasPrefix(".zipman-") })
    check("ad önerisi", Compressor.suggestedName([out("src/şğü.txt")]) == "şğü" && Compressor.suggestedName(items) == "src" && Compressor.suggestedName([out("src")]) == "src")
    // Düzenleme
    func sha(_ u: URL) -> Data { (try? Data(contentsOf: u)) ?? Data() }
    try "yeni".write(to: out("yeni ğ.txt"), atomically: true, encoding: .utf8)
    try "değişti".write(to: out("degisen.tmp"), atomically: true, encoding: .utf8)
    for (f, pw) in [("7z", ""), ("zip", ""), ("tar", ""), ("tar.gz", ""), ("tar.xz", ""), ("7z", "gizliş"), ("zip", "gizli")] {
        var o = CompressOptions(); o.format = .init(rawValue: f)!; o.password = pw; o.hideNames = true
        let t = f + (pw.isEmpty ? "" : "+şifre"), p: String? = pw.isEmpty ? nil : pw
        let au = try Compressor.run([out("src"), out("pkg2")], name: "düz-" + t, in: d, o)
        setxattr(au.path, "com.apple.quarantine", "0081;0;T;", 9, 0, 0)
        var a = try Archive(au, password: p); let n0 = a.fileCount
        check("\(t) düzenlenebilir", a.readOnlyReason == nil)
        a = try a.apply(.add([out("yeni ğ.txt"), out("pkg2")], into: "src/alt klasör"))
        check("\(t) ekleme", a.fileCount == n0 + 2 && a.node("src/alt klasör/yeni ğ.txt") != nil && a.node("src/alt klasör/pkg2/r.bin") != nil)
        a = try a.apply(.replace("src/şğü.txt", with: out("degisen.tmp")))
        let x = out("düz-o-" + t); try a.extract(to: x, onConflict: keep)
        check("\(t) içerik güncelleme", a.fileCount == n0 + 2 && (try? String(contentsOf: x.appendingPathComponent("src/şğü.txt"), encoding: .utf8)) == "değişti")
        check("\(t) diğer dosya aynı", fm.contentsEqual(atPath: x.path + "/pkg2/r.bin", andPath: d.path + "/pkg2/r.bin"))
        a = try a.apply(.rename("src/alt klasör", to: "ÇOK yeni"))
        check("\(t) klasör adı", a.node("src/ÇOK yeni/pkg2/r.bin") != nil && a.node("src/alt klasör") == nil && a.fileCount == n0 + 2)
        a = try a.apply(.rename("src/w*.txt", to: "yıldız?.txt"))
        check("\(t) jokerli ad", a.node("src/yıldız?.txt") != nil && a.node("src/wx.txt") != nil)
        a = try a.apply(.delete(["src/ÇOK yeni", "src/@at.txt"]))
        check("\(t) silme", a.node("src/ÇOK yeni") == nil && a.node("src/@at.txt") == nil && a.node("src/wx.txt") != nil && a.node("pkg2/r.bin") != nil)
        check("\(t) ad çakışması reddi", fails { _ = try a.apply(.rename("src/wx.txt", to: "-dash.txt")) }.contains("already exists"))
        check("\(t) tümünü silme reddi", fails { _ = try a.apply(.delete(["src", "pkg2"])) }.contains("no files"))
        check("\(t) karantina korunur", getxattr(au.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        if f == "7z" && !pw.isEmpty { check("\(t) adlar hâlâ gizli", fails { _ = try Archive(au, password: nil) } == "passwordRequired") }
        if !pw.isEmpty {
            let h = sha(au)
            if f == "zip" {
                let b = try Archive(au, password: nil); check("\(t) parolasız düzenleme istenir", fails { _ = try b.apply(.add([out("yeni ğ.txt")], into: "")) } == "passwordRequired")
                let c = try Archive(au, password: "x"); check("\(t) yanlış parolayla yazmaz", fails { _ = try c.apply(.add([out("yeni ğ.txt")], into: "")) } == "wrongPassword" && sha(au) == h)
            }
        }
    }
    let im = try A("implicit.zip").apply(.rename("a", to: "ş")); check("örtük klasör adı", im.node("ş/b/c.txt") != nil && im.fileCount == 1)
    let s1 = try A("n.7z"), s2 = try A("n.7z"); _ = try s1.apply(.delete(["src/wx.txt"]))
    check("dışarıdan değişen arşive yazmaz", fails { _ = try s2.apply(.delete(["src/@at.txt"])) }.contains("another application"))
    let h1 = sha(out("n.7z")), a3 = try A("n.7z"), jc = Job(); jc.cancel()
    check("iptal arşivi bozmaz", fails { _ = try a3.apply(.delete(["src/@at.txt"]), job: jc) } == "cancelled" && sha(out("n.7z")) == h1)
    check("okunamayan ekleme arşivi bozmaz", fails { _ = try a3.apply(.add([out("pkg")], into: "")) } != "ok" && sha(out("n.7z")) == h1)
    check("kendini ekleyemez", fails { _ = try a3.apply(.add([out("n.7z")], into: "")) }.contains("to itself"))
    check("üst klasörünü ekleyemez", fails { _ = try a3.apply(.add([d], into: "")) }.contains("to itself"))
    try fm.createDirectory(at: out("cak"), withIntermediateDirectories: true); try "x".write(to: out("cak/src"), atomically: true, encoding: .utf8)
    check("dosya/klasör çakışması", fails { _ = try a3.apply(.add([out("cak/src")], into: "")) }.contains("same name"))
    check("parçalı salt okunur", try Archive(v1, password: nil).readOnlyReason != nil)
    check("bz2 tekil salt okunur", try A("s.txt.bz2").readOnlyReason != nil)
    chmod(d.path + "/q.zip", 0o444); check("izinsiz arşiv salt okunur", try A("q.zip").readOnlyReason != nil)
    check("düzenleme kalıntısı yok", try !fm.contentsOfDirectory(atPath: d.path).contains { $0.hasPrefix(".zipman-") })
    // Hash: sonuçlar 7zz'den bağımsız hesaplanan değerlerle (Tests/hashes.py) karşılaştırılır
    let ref = try String(contentsOf: out("hashes.txt"), encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
    for f in ["hash ş*.bin", "bos.bin"] {
        let r = try Hasher7z.run([out(f)]), mine = ref.filter { $0[0] == (f == "bos.bin" ? "bos" : "dolu") }
        check("\(f): 10 hash", r.count == 10 && mine.count == 10)
        for l in mine { check("\(f) \(l[1])", r.first { $0.algorithm.id == l[1] }?.value == l[2]) }
    }
    check("tek hash", try Hasher7z.run([out("bos.bin")], ids: ["SHA256"]).map(\.algorithm.id) == ["SHA256"])
    check("klasör hash", try Hasher7z.run([out("hashdir")], ids: ["MD5"]).map(\.file).sorted() == ["hashdir/alt/b.txt", "hashdir/ğ.txt"])
    check("olmayan dosya hatası", fails { _ = try Hasher7z.run([out("yok.bin")]) } != "ok")
    check("boş klasör hatası", fails { _ = try Hasher7z.run([out("bosdir")]) }.contains("no files"))
    check("hash sınırı", fails { _ = try Hasher7z.expand([out("hashdir")], limit: 1) }.contains("Too many"))
    let jh = Job(); jh.cancel(); check("hash iptal", fails { _ = try Hasher7z.run([out("bos.bin")], job: jh) } == "cancelled")
    let h64 = String(repeating: "ab", count: 32)
    let forms: [(String, String)] = [(h64.uppercased(), h64), (h64 + "  ubuntu.iso", h64), ("SHA256 (x.iso) = " + h64, h64), ("sha256:" + h64, h64),
                                     ("  " + h64 + "\n", h64), ("83:62:9B:64", "83629b64"), (h64 + " *deadbeef", h64)]
    for (t, e) in forms { check("ayrıştır: \(t.prefix(20))", Hasher7z.parse(t) == e) }
    check("eksik hash reddi", Hasher7z.parse(String(h64.dropLast())) == nil && Hasher7z.parse("merhaba") == nil && Hasher7z.parse("") == nil)
    check("gizlilik engeli tanınır", Engine.isPrivacyBlock("ERROR: /a b.exe : opening : errno=1 : Operation not permitted"))
    check("normal izin hatası gizlilik sayılmaz", !Engine.isPrivacyBlock("ERROR: /a : opening : errno=13 : Permission denied") && !Engine.isPrivacyBlock("errno=17"))
    check("iç içe EPERM tanınır", Engine.isPrivacyBlock(NSError(domain: NSCocoaErrorDomain, code: 257, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 1)])))
    check("EACCES gizlilik sayılmaz", !Engine.isPrivacyBlock(NSError(domain: NSPOSIXErrorDomain, code: 13)))
    check("gerçek EACCES ayrı hata", fails { _ = try A("okunmaz.zip") }.hasPrefix("failed"))
    // Paket (.app) hash'i
    func app(_ n: String) throws -> [Hasher7z.Result] { try Hasher7z.run([out(n)]) }
    let a1 = try app("Bir ş.app")
    check(".app tek satır", a1.count == 10 && Set(a1.map(\.file)) == ["Bir ş.app"] && a1.allSatisfy(\.bundle))
    let expect = try String(contentsOf: out("apphash.txt"), encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
    for l in expect { check(".app \(l[0]) bağımsız hesapla aynı", a1.first { $0.algorithm.id == l[0] }?.value == l[1]) }
    check(".app tek algoritma", try Hasher7z.run([out("Bir ş.app")], ids: ["SHA256"]).map(\.value) == [a1.first { $0.algorithm.id == "SHA256" }!.value])
    let h0 = a1.map(\.value)
    try fm.copyItem(at: out("Bir ş.app"), to: out("kopya.app")); check(".app kopyası aynı", try app("kopya.app").map(\.value) == h0)
    chmod(d.path + "/kopya.app/Contents/MacOS/run", 0o644); check(".app izin değişimi yakalanır", zip(try app("kopya.app").map(\.value), h0).allSatisfy { $0 != $1 })
    chmod(d.path + "/kopya.app/Contents/MacOS/run", 0o755); check(".app geri dönünce aynı", try app("kopya.app").map(\.value) == h0)
    try "x".write(to: out("kopya.app/Contents/yeni.txt"), atomically: true, encoding: .utf8); check(".app ek dosya yakalanır", zip(try app("kopya.app").map(\.value), h0).allSatisfy { $0 != $1 })
    check(".app ve dosya birlikte", try Hasher7z.run([out("Bir ş.app"), out("bos.bin")], ids: ["MD5"]).map(\.file) == ["Bir ş.app", "bos.bin"])
    check("normal klasör paket değil", !Hasher7z.isBundle(out("hashdir")))
    check("parçalı tanınır", try Archive(v1, password: nil).isVolume && !A("e.zip").isVolume)
} catch { print("✗ beklenmeyen hata:", error); bad += 1 }
do {
    check("sürüm karşılaştırma", Update.newer("v0.10.0", than: "0.9.9") && !Update.newer("0.7.0", than: "0.7.0") && !Update.newer("0.6.9", than: "0.7.0") && Update.newer("1.0.0", than: "0.99.99"))
    check("bozuk sürüm reddi", ["", "1.2", "1.2.3.4", "1.2.x", "v1..2", "1.2.3-beta", "1.2.9999999", "-1.2.3"].allSatisfy { Update.parts($0) == nil })
    let data = Data("dmg".utf8), h = "cb7dc44b1c6a1d4f6f9a3b5a2d4c4ef0"
    let real = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    func rel(_ v: String, sha: String? = nil, body: String? = nil, url: String? = nil, draft: Bool = false, size: Int = 3) -> [String: Any] {
        ["tag_name": "v" + v, "draft": draft, "prerelease": true, "body": body ?? "SHA-256: \(real)", "assets": [["name": "ZipMan-\(v).dmg", "size": size,
          "digest": "sha256:" + (sha ?? real), "browser_download_url": url ?? "https://github.com/hilmiesen/ZipMan/releases/download/v\(v)/ZipMan-\(v).dmg"] as [String: Any]]] }
    func pick(_ r: [[String: Any]]) throws -> String? { try Update.latest(JSONSerialization.data(withJSONObject: r), current: "0.7.0")?.version }
    check("en yeni seçilir", try pick([rel("0.7.1"), rel("0.10.0"), rel("0.9.0"), rel("0.7.0")]) == "0.10.0")
    check("aynı/eski önerilmez", try pick([rel("0.7.0"), rel("0.6.0")]) == nil)
    check("taslak atlanır", try pick([rel("0.8.0", draft: true)]) == nil)
    check("yabancı adres atlanır", try pick([rel("0.8.0", url: "https://example.com/ZipMan-0.8.0.dmg")]) == nil)
    check("nottaki SHA farklıysa atlanır", try pick([rel("0.8.0", body: "x")]) == nil && pick([rel("0.8.0", sha: h)]) == nil)
    check("aşırı boyut atlanır", try pick([rel("0.8.0", size: Update.maxSize + 1)]) == nil)
    let u = Update(version: "0.8.0", file: "x.dmg", url: Update.feed, size: 3, sha256: real), to = out("indir ş.dmg")
    check("bozuk indirme reddi", fails { try u.save(Data("dmh".utf8), to: to) } != "ok" && !has("indir ş.dmg"))
    try u.save(data, to: to)
    var q = [CChar](repeating: 0, count: 200); getxattr(to.path, "com.apple.quarantine", &q, 199, 0, 0)
    check("indirme karantinalı", String(cString: q).hasPrefix("0081;") && String(cString: q).contains(";ZipMan;"))
    try u.save(data, to: to)
    check("yazılan içerik aynı, kalıntı yok", try Data(contentsOf: to) == data && !fm.contentsOfDirectory(atPath: d.path).contains { $0.hasPrefix(".zipman-") })
} catch { print("✗ beklenmeyen hata:", error); bad += 1 }
print(bad == 0 ? "TÜMÜ GEÇTİ" : "\(bad) BAŞARISIZ"); exit(bad == 0 ? 0 : 1)
