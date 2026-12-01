import Foundation

struct CompressOptions {
    enum Format: String, CaseIterable { case sevenZ = "7z", zip, tar, tarGz = "tar.gz", tarXz = "tar.xz" }
    var format: Format = .sevenZ
    var level = 5
    var password = ""
    var hideNames = false
    var volume = ""      // "100m" gibi; boşsa bölünmez
    var supportsPassword: Bool { format == .sevenZ || format == .zip }
}

enum Compressor {
    /// Tek öğede öğenin adı, çoklu seçimde üst klasörün adı (7-Zip gibi).
    static func suggestedName(_ items: [URL]) -> String {
        if items.count == 1 {
            var dir: ObjCBool = false
            FileManager.default.fileExists(atPath: items[0].path, isDirectory: &dir)
            return dir.boolValue && items[0].pathExtension != "app" ? items[0].lastPathComponent : items[0].deletingPathExtension().lastPathComponent
        }
        let p = items[0].deletingLastPathComponent().lastPathComponent
        return p.isEmpty || p == "/" ? "Archive" : p
    }

    /// Gizli ara klasörde üretir, bitince taşır. Var olan dosyanın üzerine asla yazmaz.
    @discardableResult
    static func run(_ items: [URL], name: String, in dir: URL, _ o: CompressOptions, job: Job = Job()) throws -> URL {
        let fm = FileManager.default
        let stage = dir.appendingPathComponent(".zipman-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let ext = o.format.rawValue
        if o.format == .zip && !o.password.allSatisfy(\.isASCII) {
            throw ZError.failed("ZIP passwords can only contain ASCII characters. Choose 7z instead.")
        }
        let first = stage.appendingPathComponent("a.\(ext)")
        // -snl: sembolik bağlar bağ olarak kalsın (.app paketleri bozulmasın). -spd: * ve ? düz karakter.
        var common = ["-bsp1", "-snl", "-spd", "-xr!.DS_Store"]
        // Diskteki tam yazımı kullan: 7zz NFC/NFD farkını aynı ad saymaz ve dosyayı sessizce atlar.
        var paths = try items.map { u -> String in
            try onDisk(u.path)
        }
        let expected = count(items)
        var pw: String?
        var type = ext
        if o.format == .tarGz || o.format == .tarXz {
            let tar = stage.appendingPathComponent(name + ".tar")
            try Engine.run(["a", "-ttar"] + common + [tar.path, "--"] + paths, password: nil, job: job, strict: true)
            paths = [tar.path]; type = o.format == .tarGz ? "gzip" : "xz"; common = ["-bsp1", "-spd"]
        }
        var args = ["a", "-t" + type] + common
        if o.format != .tar { args.append("-mx=\(o.level)") }
        if o.format == .zip { args.append("-mcu=on") } // UTF-8 adlar
        if !o.volume.isEmpty { args.append("-v" + o.volume) }
        if o.supportsPassword && !o.password.isEmpty {
            args.append("-p"); pw = o.password + "\n" + o.password // değer yok: stdin'den sorulur
            if o.format == .sevenZ && o.hideNames { args.append("-mhe=on") }
            if o.format == .zip { args.append("-mem=AES256") }
        }
        try Engine.run(args + [first.path, "--"] + paths, password: pw, job: job, strict: true)
        let parts = try fm.contentsOfDirectory(atPath: stage.path).filter { $0.hasPrefix("a.\(ext)") && !$0.hasSuffix(".tmp") }
        guard !parts.isEmpty else { throw ZError.failed("The archive could not be created.") }
        // Son güvence: seçilen her öğe gerçekten arşivde mi?
        let check = try Archive(stage.appendingPathComponent(parts.sorted()[0]), password: pw == nil ? nil : o.password, job: job)
        guard check.fileCount == expected else {
            throw ZError.failed("The archive has \(check.fileCount) files instead of \(expected), so it was not created.")
        }
        let suffixes = parts.map { String($0.dropFirst("a.\(ext)".count)) }.sorted()
        var base = name, i = 2
        while suffixes.contains(where: { fm.fileExists(atPath: dir.appendingPathComponent("\(base).\(ext)\($0)").path) }) { base = "\(name) \(i)"; i += 1 }
        for s in suffixes { try fm.moveItem(at: stage.appendingPathComponent("a.\(ext)\(s)"), to: dir.appendingPathComponent("\(base).\(ext)\(s)")) }
        return dir.appendingPathComponent("\(base).\(ext)\(suffixes[0])")
    }

    /// Yolun son parçasını diskteki tam Unicode yazımıyla verir (7zz NFC ile NFD'yi ayrı ad sayar).
    static func onDisk(_ path: String) throws -> String {
        let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        guard let real = try FileManager.default.contentsOfDirectory(atPath: parent).first(where: { $0 == name }) else { throw ZError.failed("Not found: \(name)") }
        return (parent == "/" ? "" : parent) + "/" + real
    }

    /// Arşivde olması gereken dosya sayısı (.DS_Store hariç, sembolik bağlar izlenmez).
    private static func count(_ items: [URL]) -> Int {
        items.reduce(0) { n, u in
            let t = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType
            guard t == .typeDirectory else { return n + (u.lastPathComponent == ".DS_Store" ? 0 : 1) }
            guard let e = FileManager.default.enumerator(atPath: u.path) else { return n }
            var k = 0
            while let p = e.nextObject() as? String {
                if (p as NSString).lastPathComponent != ".DS_Store", e.fileAttributes?[.type] as? FileAttributeType != .typeDirectory { k += 1 }
            }
            return n + k
        }
    }
}
