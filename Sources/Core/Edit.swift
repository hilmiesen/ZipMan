import Foundation
import Darwin

/// Var olan arşivi değiştirme. Asıl dosyaya dokunulmaz: kopya değiştirilir, sınanır,
/// beklenen içerikle karşılaştırılır ve ancak her şey tutarsa atomik olarak yerine konur.
extension Archive {
    enum Edit {
        case add([URL], into: String)           // aynı adlı dosyanın üzerine yazar
        case replace(String, with: URL)         // arşivdeki tek dosyanın yeni içeriği
        case delete([String])
        case rename(String, to: String)         // yalnızca son ad değişir
    }

    /// nil ise düzenlenebilir; değilse kullanıcıya gösterilecek neden.
    var readOnlyReason: String? {
        let packs = ["tar (gzip)", "tar (xz)", "tar (bzip2)"]
        if original.pathExtension.count == 3, Int(original.pathExtension) != nil { return "Split archives cannot be edited." }
        if !simple || !(["7z", "zip", "tar"] + packs).contains(type) { return "This archive type (\(type)) is read-only." }
        let fm = FileManager.default, real = original.resolvingSymlinksInPath()
        if !fm.isWritableFile(atPath: real.path) || !fm.isWritableFile(atPath: real.deletingLastPathComponent().path) { return "You don't have permission to write to the archive or its folder." }
        return nil
    }

    struct Entry: Equatable {
        let size: Int64?
        let crc: String
        init(size: Int64?, crc: String) { self.size = size; self.crc = crc }
    }
    /// Swift String eşitliği NFC/NFD farkını yok sayar; aynı görünen adlar tek anahtardır.
    func entries() -> [String: Entry] {
        var d: [String: Entry] = [:]
        func walk(_ n: Node) { for c in n.children { if c.isDir { walk(c) } else { d[c.path] = Entry(size: c.size, crc: c.crc) } } }
        walk(root)
        return d
    }
    func node(_ path: String) -> Node? {
        var cur = root
        let parts = path.split(separator: "/").map(String.init)
        for (i, p) in parts.enumerated() {
            if let d = cur.dir(p) ?? cur.children.first(where: { $0.name == p && (i == parts.count - 1 || $0.isDir) }) { cur = d } else { return nil }
        }
        return cur
    }
    private static func under(_ p: String, _ dir: String) -> Bool { p == dir || p.hasPrefix(dir + "/") }
    private static func anyEncrypted(_ n: Node) -> Bool { n.encrypted || n.children.contains(where: anyEncrypted) }

    /// Değişikliği uygular ve yeniden açılmış arşivi döndürür.
    func apply(_ edit: Edit, job: Job = Job()) throws -> Archive {
        if let r = readOnlyReason { throw ZError.failed(r) }
        guard stamp == Archive.stamp(original) else { throw ZError.failed("The archive was changed by another application. Close it and open it again.") }
        let fm = FileManager.default, target = original.resolvingSymlinksInPath()
        let before = entries()
        guard before.count == fileCount else { throw ZError.failed("The archive contains several files with the same name and cannot be edited safely.") }

        let encrypted = Archive.anyEncrypted(root)
        var hidden = false
        if password != nil && type == "7z" {
            do { try Engine.run(["l", "--", file.path], password: nil) } catch ZError.passwordRequired { hidden = true }
        }
        if encrypted || hidden {
            if password == nil { throw ZError.passwordRequired }
            try Engine.run(["t", "-bsp1", "--", file.path], password: password, job: job) // parola gerçekten doğru mu?
        }
        let pw = encrypted || hidden ? password.map { $0 + "\n" + $0 } : nil

        let stage = target.deletingLastPathComponent().appendingPathComponent(".zipman-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let packed = type.hasPrefix("tar (")
        let work = stage.appendingPathComponent(packed ? "w.tar" : "w." + (type == "7z" ? "7z" : type))
        try fm.copyItem(at: file, to: work)
        chmod(work.path, 0o600)

        var common = ["-bsp1", "-spd", "-t" + (packed ? "tar" : type)]
        if pw != nil {
            common.append("-p")
            if hidden { common.append("-mhe=on") }
            if type == "zip" { common.append("-mem=AES256") }
        }
        var expected = before, changed: Set<String> = []

        switch edit {
        case .delete(let paths):
            guard !paths.isEmpty else { return self }
            expected = before.filter { p in !paths.contains { Archive.under(p.key, $0) } }
            if expected.isEmpty { throw ZError.failed("This would leave no files in the archive. You can delete the archive in Finder instead.") }
            try Engine.run(["d"] + common + [work.path, "--"] + paths, password: pw, job: job, strict: true)

        case .rename(let old, let name):
            guard !name.isEmpty, !name.contains("/"), name != ".", name != "..", !name.contains(where: \.isNewline) else { throw ZError.failed("Invalid name.") }
            let new = old.split(separator: "/").dropLast().map { $0 + "/" }.joined() + name
            if new == old { return self }
            if node(new) != nil { throw ZError.failed("An item named “\(name)” already exists.") }
            expected = [:]
            for (p, e) in before { expected[Archive.under(p, old) ? new + p.dropFirst(old.count) : p] = e }
            // Klasörün her öğesi ayrı verilir; arşivde klasör kaydı olmasa da çalışır.
            var pairs: [String] = []
            func collect(_ n: Node) {
                if !n.isDir || n.explicit { pairs += [n.path, new + n.path.dropFirst(old.count)] }
                n.children.forEach(collect)
            }
            if let n = node(old) { collect(n) }
            // ~1 MB argüman sınırını aşmamak için parçalar hâlinde.
            for i in stride(from: 0, to: pairs.count, by: 400) {
                try Engine.run(["rn"] + common + [work.path, "--"] + pairs[i..<min(i + 400, pairs.count)], password: pw, job: job, strict: true)
            }

        case .add(let urls, let base):
            try insert(urls.map { ($0, nil) }, base)
        case .replace(let path, let url):
            guard let n = node(path), !n.isDir else { throw ZError.failed("The file was not found in the archive.") }
            try insert([(url, n.name)], path.split(separator: "/").dropLast().joined(separator: "/"))
        }

        func insert(_ items: [(URL, String?)], _ base: String) throws {
            let tree = stage.appendingPathComponent("tree")
            try fm.createDirectory(at: tree, withIntermediateDirectories: false)
            // POSIX çağrıları: Foundation adları NFD'ye çevirir, arşivdeki adla uyuşmaz.
            var dir = tree.path
            for p in base.split(separator: "/") {
                guard p != "..", p != "." else { throw ZError.failed("Invalid folder.") }
                dir += "/" + p
                guard mkdir(dir, 0o755) == 0 else { throw ZError.failed(String(cString: strerror(errno))) }
            }
            var args: [String] = []
            for (k, (u, forced)) in items.enumerated() {
                let wanted = forced ?? u.lastPathComponent
                let rel = (base.isEmpty ? "" : base + "/") + wanted
                let existing = node(rel)
                var isDir: ObjCBool = false
                let link = (try? fm.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType == .typeSymbolicLink
                fm.fileExists(atPath: u.path, isDirectory: &isDir)
                let folder = isDir.boolValue && !link
                if let existing, existing.isDir != folder { throw ZError.failed("“\(wanted)”: a file and a folder have the same name.") }
                if u.resolvingSymlinksInPath() == target { throw ZError.failed("An archive cannot be added to itself.") }
                if folder && Archive.under(target.path, u.resolvingSymlinksInPath().path) { throw ZError.failed("The folder containing the archive cannot be added to itself.") }
                let onDisk = (try? fm.contentsOfDirectory(atPath: u.deletingLastPathComponent().path).first { $0 == u.lastPathComponent }) ?? nil
                let exact = existing?.name ?? forced ?? onDisk ?? wanted // arşivdeki yazım önceliklidir
                let tmp = tree.path + "/.t\(k)"
                try fm.copyItem(atPath: u.path, toPath: tmp) // APFS'te anlık klon
                guard rename(tmp, dir + "/" + exact) == 0 else { throw ZError.failed(String(cString: strerror(errno))) }
                args.append((base.isEmpty ? "" : base + "/") + exact)
            }
            guard let e = fm.enumerator(atPath: dir) else { throw ZError.failed("The items could not be read.") }
            while let p = e.nextObject() as? String {
                let t = e.fileAttributes?[.type] as? FileAttributeType
                if t == .typeDirectory || (p as NSString).lastPathComponent == ".DS_Store" && !args.contains((base.isEmpty ? "" : base + "/") + p) { continue }
                let full = (base.isEmpty ? "" : base + "/") + p
                expected[full] = Entry(size: t == .typeRegular ? (e.fileAttributes?[.size] as? NSNumber)?.int64Value : nil, crc: "")
                changed.insert(full)
            }
            let skip = args.contains { $0.hasSuffix(".DS_Store") } ? [] : ["-xr!.DS_Store"]
            try Engine.run(["a"] + common + ["-snl"] + skip + [work.path, "--"] + args, password: pw, job: job, strict: true, cwd: tree.path)
        }

        // Sonuç: tar.gz ise yeniden paketle. Adı asıl dosyayla aynı olmalı (içteki ad buna bağlı).
        let out = stage.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: false)
        let final = out.appendingPathComponent(target.lastPathComponent)
        if packed {
            let inner = stage.appendingPathComponent("inner"); try fm.createDirectory(at: inner, withIntermediateDirectories: false)
            let tar = inner.appendingPathComponent(file.lastPathComponent)
            try fm.moveItem(at: work, to: tar)
            let t = String(type.dropFirst(5).dropLast())
            try Engine.run(["a", "-bsp1", "-spd", "-t" + t, final.path, "--", tar.lastPathComponent], password: nil, job: job, strict: true, cwd: inner.path)
        } else { try fm.moveItem(at: work, to: final) }

        // Doğrulama
        let check = try Archive(final, password: password, job: job)
        try Engine.run(["t", "-bsp1", "--", check.file.path], password: password, job: job)
        let after = check.entries()
        func bad(_ m: String) -> ZError { .failed("The change could not be verified, so the archive was left untouched. (\(m))") }
        guard check.type == type, check.fileCount == after.count, Set(after.keys) == Set(expected.keys) else { throw bad("content list differs") }
        for (p, e) in expected {
            let a = after[p]!
            if changed.contains(p) { if let s = e.size, a.size != s { throw bad("size: \(p)") } }
            else if a.size != e.size || (!e.crc.isEmpty && a.crc != e.crc) { throw bad("damaged file: \(p)") }
        }
        if hidden {
            do { try Engine.run(["l", "--", check.file.path], password: nil); throw bad("file names are exposed") } catch ZError.passwordRequired {}
        }
        if encrypted || hidden {
            for p in changed { if let n = check.node(p), !n.encrypted, (n.size ?? 0) > 0 { throw bad("not encrypted: \(p)") } }
        }
        guard stamp == Archive.stamp(original) else { throw ZError.failed("The archive was changed by another application in the meantime and was left untouched.") }
        if job.cancelled { throw ZError.cancelled }
        // İzinler, etiketler ve karantina işareti korunur.
        // (replaceItemAt kullanılmaz: karantina işaretini düşürüyor.)
        var st = Darwin.stat()
        guard lstat(target.path, &st) == 0, copyfile(target.path, final.path, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL)) == 0 else { throw bad("metadata") }
        var q = [UInt8](repeating: 0, count: 1024)
        let n = getxattr(target.path, "com.apple.quarantine", &q, q.count, 0, 0)
        if n > 0, setxattr(final.path, "com.apple.quarantine", q, n, 0, 0) != 0 { throw bad("quarantine") }
        chmod(final.path, st.st_mode & 0o7777)
        guard rename(final.path, target.path) == 0 else { throw ZError.failed(String(cString: strerror(errno))) }
        return try Archive(original, password: password, job: Job())
    }
}
