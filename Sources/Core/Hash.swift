import Foundation

enum Hasher7z {
    /// 7zz adı, görünen ad, hex uzunluğu, kasıtlı değişikliğe karşı güvenli mi
    struct Algorithm { let id: String, title: String, length: Int, secure: Bool }
    static let all: [Algorithm] = [
        .init(id: "CRC32", title: "CRC-32", length: 8, secure: false), .init(id: "CRC64", title: "CRC-64", length: 16, secure: false),
        .init(id: "XXH64", title: "XXH64", length: 16, secure: false), .init(id: "MD5", title: "MD5", length: 32, secure: false),
        .init(id: "SHA1", title: "SHA-1", length: 40, secure: false), .init(id: "SHA256", title: "SHA-256", length: 64, secure: true),
        .init(id: "SHA384", title: "SHA-384", length: 96, secure: true), .init(id: "SHA512", title: "SHA-512", length: 128, secure: true),
        .init(id: "SHA3-256", title: "SHA3-256", length: 64, secure: true), .init(id: "BLAKE2sp", title: "BLAKE2sp", length: 64, secure: true)]

    struct Result {
        let file: String, algorithm: Algorithm, value: String
        var bundle = false // .app gibi bir paketin tüm içeriğinin parmak izi
    }

    /// Finder'ın tek dosya gibi gösterdiği klasör (.app, .bundle…).
    static func isBundle(_ u: URL) -> Bool {
        let v = try? u.resourceValues(forKeys: [.isPackageKey, .isDirectoryKey, .isSymbolicLinkKey])
        return v?.isSymbolicLink != true && v?.isDirectory == true && (v?.isPackage == true || u.pathExtension.lowercased() == "app")
    }

    private static func lines(_ text: String) -> [String] { text.components(separatedBy: CharacterSet(charactersIn: "\r\n\u{8}")) }

    /// Paketin tek parmak izi: yola göre sıralı "<hash>  <yol>" listesinin hash'i. Sembolik bağlar hedefleriyle,
    /// çalıştırma izni "x" ile katılır; böylece tek bir dosya değişse, eklense veya silinse sonuç değişir.
    static func bundle(_ u: URL, _ algos: [Algorithm], job: Job) throws -> [Result] {
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: u.path) else { throw ZError.failed("The folder could not be read: \(u.lastPathComponent)") }
        var files: [(path: String, exec: Bool)] = [], links: [(String, String)] = []
        for case let p as String in e {
            let t = e.fileAttributes?[.type] as? FileAttributeType
            if t == .typeSymbolicLink { links.append((p, try fm.destinationOfSymbolicLink(atPath: u.path + "/" + p))) }
            else if t == .typeRegular, (p as NSString).lastPathComponent != ".DS_Store" {
                files.append((p, ((e.fileAttributes?[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o100 != 0))
            }
        }
        if files.isEmpty { throw ZError.failed("There are no files to hash.") }
        // Tek 7zz çalıştırması tüm ağacı okur; çıktı tablosundan yalnızca beklediğimiz normal dosyalar alınır.
        let top = try fm.contentsOfDirectory(atPath: u.path).filter { $0 != ".DS_Store" }
        let text = try Engine.run(["h", "-spd", "-snl"] + algos.map { "-scrc" + $0.id } + ["--"] + top, password: nil, job: job, cwd: u.path)
        // Sütunların sırası 7zz'ye aittir (istenen sıra değil); başlık satırından okunur.
        var ambiguous: Set<String> = []
        var order: [Algorithm] = [], values: [String: [String: String]] = [:]
        for line in lines(text) {
            if order.isEmpty {
                let cols = line.split(separator: " ").map(String.init)
                if cols.count == algos.count + 2, cols.suffix(2) == ["Size", "Name"] { order = cols.dropLast(2).compactMap { c in algos.first { $0.id == c } } }
                continue
            }
            var rest = Substring(line), row: [String: String] = [:]
            for a in order {
                let v = rest.prefix(a.length)
                guard v.count == a.length, v.allSatisfy({ $0.isASCII && $0.isHexDigit }), rest.dropFirst(a.length).first == " " else { row = [:]; break }
                row[a.id] = v.lowercased(); rest = rest.dropFirst(a.length + 1)
            }
            rest = rest.drop { $0 == " " }
            let size = rest.prefix { $0.isNumber }
            if row.count == algos.count, !size.isEmpty, rest.dropFirst(size.count).hasPrefix("  ") {
                let name = String(rest.dropFirst(size.count + 2))
                if values[name] != nil { ambiguous.insert(name) } // 7zz özel karakterleri değiştirir: iki ad aynı görünebilir
                values[name] = row
            }
        }
        let sorted = files.sorted { $0.path.precomposedStringWithCanonicalMapping < $1.path.precomposedStringWithCanonicalMapping }
        var manifest = [String](repeating: "", count: algos.count)
        for f in sorted {
            var row = ambiguous.contains(f.path) ? nil : values[f.path]
            if row == nil { // tabloda farklı yazılan adlar (ör. satır sonu içeren) tek tek hesaplanır
                row = [:]
                for r in try single(URL(fileURLWithPath: u.path + "/" + f.path), f.path, algos, job: job) { row![r.algorithm.id] = r.value }
            }
            for (i, a) in algos.enumerated() { manifest[i] += "\(row![a.id]!) \(f.exec ? "x" : "-") \(f.path.precomposedStringWithCanonicalMapping)\n" }
        }
        for l in links.sorted(by: { $0.0 < $1.0 }) { for i in algos.indices { manifest[i] += "link \(l.0.precomposedStringWithCanonicalMapping) -> \(l.1)\n" } }
        let t = try Archive.tempDir(); defer { try? fm.removeItem(at: t) }
        return try algos.enumerated().map { i, a in
            let m = t.appendingPathComponent(a.id)
            try manifest[i].write(to: m, atomically: true, encoding: .utf8)
            return Result(file: u.lastPathComponent, algorithm: a, value: try single(m, u.lastPathComponent, [a], job: job)[0].value, bundle: true)
        }
    }

    /// Klasörleri içindeki dosyalara açar (sembolik bağlar ve .DS_Store hariç).
    static func expand(_ urls: [URL], limit: Int = 5000) throws -> [(URL, String)] {
        let fm = FileManager.default
        var out: [(URL, String)] = []
        func type(_ u: URL) -> FileAttributeType? { (try? fm.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType }
        for u in urls {
            if type(u) == .typeDirectory {
                guard let e = fm.enumerator(atPath: u.path) else { throw ZError.failed("The folder could not be read: \(u.lastPathComponent)") }
                for case let p as String in e where e.fileAttributes?[.type] as? FileAttributeType == .typeRegular && (p as NSString).lastPathComponent != ".DS_Store" {
                    out.append((u.appendingPathComponent(p), u.lastPathComponent + "/" + p))
                    if out.count > limit { break }
                }
            } else if type(u.resolvingSymlinksInPath()) == .typeRegular {
                out.append((u.resolvingSymlinksInPath(), u.lastPathComponent))
            } else { throw ZError.failed("The file could not be read: \(u.lastPathComponent)") }
            if out.count > limit { throw ZError.failed("Too many files. Select at most \(limit) files.") }
        }
        if out.isEmpty { throw ZError.failed("There are no files to hash.") }
        return out
    }

    private static func single(_ u: URL, _ name: String, _ algos: [Algorithm], job: Job) throws -> [Result] {
        let text = try Engine.run(["h", "-bsp1", "-spd"] + algos.map { "-scrc" + $0.id } + ["--", try Compressor.onDisk(u.path)], password: nil, job: job, strict: true)
        var found: [String: String] = [:]
        // -bsp1 ilerlemesi satırı \r ve \u{8} ile yeniden yazar; her parça ayrı satır sayılır.
        for line in lines(text) {
            guard let r = line.range(of: " for data:") else { continue }
            found[line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)] = line[r.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
        }
        return try algos.map { a in
            guard let v = found[a.id], v.count == a.length, v.allSatisfy(\.isHexDigit) else { throw ZError.failed("\(a.title) could not be calculated: \(name)") }
            return Result(file: name, algorithm: a, value: v)
        }
    }

    /// ids boşsa tüm algoritmalar.
    static func run(_ urls: [URL], ids: [String] = [], job: Job = Job()) throws -> [Result] {
        let algos = ids.isEmpty ? all : all.filter { ids.contains($0.id) }
        let bundles = urls.filter(isBundle), plain = urls.filter { !isBundle($0) }
        let files = plain.isEmpty ? [] : try expand(plain)
        let track = job.onProgress
        if files.count > 1 { job.onProgress = nil }
        defer { job.onProgress = track }
        var out: [Result] = []
        for b in bundles { out += try bundle(b, algos, job: job) }
        for (i, (u, name)) in files.enumerated() {
            out += try single(u, name, algos, job: job)
            if files.count > 1 { track?(100 * (i + 1) / files.count) }
        }
        return out
    }

    /// Yapıştırılan metindeki hash: "abc…  dosya.iso", "SHA256 (x) = abc…", "sha256:abc…" biçimlerini anlar.
    static func parse(_ s: String) -> String? {
        let lengths = Set(all.map(\.length))
        func clean(_ t: String) -> String? {
            lengths.contains(t.count) && t.allSatisfy { $0.isASCII && $0.isHexDigit } ? t.lowercased() : nil
        }
        let compact = s.filter { !$0.isWhitespace && $0 != ":" && $0 != "-" } // "AB:CD:…" ve boşluklu yazım
        if let c = clean(compact) { return c }
        // Dosya adı da onaltılık görünebilir; en uzun aday hash'tir.
        return s.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ":=()*")))
            .compactMap(clean).max { $0.count < $1.count }
    }
}
