import Foundation
import Darwin

enum ZError: LocalizedError {
    case passwordRequired, wrongPassword, cancelled, accessDenied, failed(String)
    var errorDescription: String? {
        switch self {
        case .passwordRequired: return "This archive is encrypted."
        case .wrongPassword: return "Wrong password."
        case .cancelled: return "The operation was cancelled."
        case .accessDenied: return "macOS is not letting ZipMan access this folder. Allow it in System Settings ▸ Privacy & Security ▸ Files & Folders ▸ ZipMan, then quit and reopen ZipMan."
        case .failed(let m): return m
        }
    }
}

/// Bir işin iptal edilebilmesini sağlar.
final class Job {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var _cancelled = false
    var onProgress: ((Int) -> Void)?
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        _cancelled = true
        if pid > 0 { kill(pid, SIGTERM) }
    }
    fileprivate func start(_ spawn: () throws -> pid_t) throws -> pid_t {
        lock.lock(); defer { lock.unlock() }
        if _cancelled { throw ZError.cancelled }
        pid = try spawn()
        return pid
    }
    /// Süreç toplanmadan önce pid unutulur; iptal başka bir sürece sinyal gönderemez.
    fileprivate func reap(_ p: pid_t) -> Int32 {
        var info = siginfo_t()
        while waitid(P_PID, id_t(p), &info, WEXITED | WNOWAIT) != 0 && errno == EINTR {}
        lock.lock(); defer { lock.unlock() }
        pid = 0
        var st: Int32 = 0
        while waitpid(p, &st, 0) < 0 && errno == EINTR {}
        return st & 0x7f == 0 ? (st >> 8) & 0xff : 255
    }
}

enum Engine {
    static var binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/7zz")

    /// Foundation.Process kullanılmaz: argümanları NFD'ye çevirir ve 7zz "ş", "ğ" içeren adları bulamaz.
    private static func spawn(_ args: [String], stdin: Int32, stdout: Int32, cwd: String?) throws -> pid_t {
        var fa: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&fa); posix_spawnattr_init(&attr)
        defer { posix_spawn_file_actions_destroy(&fa); posix_spawnattr_destroy(&attr) }
        posix_spawn_file_actions_adddup2(&fa, stdin, 0)
        posix_spawn_file_actions_adddup2(&fa, stdout, 1)
        posix_spawn_file_actions_adddup2(&fa, stdout, 2)
        if let cwd { posix_spawn_file_actions_addchdir_np(&fa, cwd) }
        var def = sigset_t(); sigemptyset(&def); sigaddset(&def, SIGPIPE)
        posix_spawnattr_setsigdefault(&attr, &def)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF))
        // Finder'dan açılan uygulamalarda locale yoktur; Türkçe adlar için UTF-8 şart.
        let env = ["LC_ALL=en_US.UTF-8", "HOME=" + NSHomeDirectory(), "TMPDIR=" + NSTemporaryDirectory()]
        var argv = ([binary.path] + args).map { strdup($0) } + [nil], envp = env.map { strdup($0) } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, binary.path, &fa, &attr, &argv, &envp)
        if rc != 0 { throw ZError.failed("Could not start 7zz: " + String(cString: strerror(rc))) }
        return pid
    }

    /// strict: 7zz uyarısı da (çıkış kodu 1, ör. okunamayan dosya) hata sayılır.
    /// macOS gizlilik koruması (TCC) dosyada EPERM döndürür; normal dosya izni eksikliği ise EACCES'tir.
    static func isPrivacyBlock(_ text: String) -> Bool { text.contains("opening : errno=1 :") }
    static func isPrivacyBlock(_ e: Error) -> Bool {
        var n: NSError? = e as NSError
        while let x = n {
            if x.domain == NSPOSIXErrorDomain && x.code == Int(EPERM) { return true }
            n = x.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    @discardableResult
    static func run(_ args: [String], password: String?, job: Job = Job(), strict: Bool = false, cwd: String? = nil) throws -> String {
        signal(SIGPIPE, SIG_IGN)
        let out = Pipe(), input = Pipe()
        let pid = try job.start { try spawn(args, stdin: input.fileHandleForReading.fileDescriptor, stdout: out.fileHandleForWriting.fileDescriptor, cwd: cwd) }
        try? out.fileHandleForWriting.close(); try? input.fileHandleForReading.close()
        // Parola argüman olarak değil stdin'den verilir: `ps` çıktısında görünmez.
        if let pw = password { try? input.fileHandleForWriting.write(contentsOf: Data((pw + "\n").utf8)) }
        try? input.fileHandleForWriting.close()
        var data = Data()
        let track = job.onProgress
        while true {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            data.append(chunk)
            if let track, let s = String(data: chunk, encoding: .utf8), let r = s.range(of: "%", options: .backwards) {
                let digits = s[..<r.lowerBound].reversed().prefix { $0.isNumber }
                if let n = Int(String(digits.reversed())), n <= 100 { track(n) }
            }
        }
        let status = job.reap(pid)
        if job.cancelled { throw ZError.cancelled }
        let text = String(decoding: data, as: UTF8.self)
        if status == 0 || (status == 1 && !strict) { return text } // 1 = uyarı
        if status != 1, text.contains("Wrong password") || (text.contains("Enter password") && password == nil) {
            throw password == nil ? ZError.passwordRequired : ZError.wrongPassword
        }
        if isPrivacyBlock(text) { throw ZError.accessDenied }
        if text.contains("Cannot open the file as") || text.contains("Can not open the file as") || text.contains("Is not archive") || text.contains("Can't open as archive") {
            throw ZError.failed("This file is not a supported archive, or it is damaged.")
        }
        let lines = text.components(separatedBy: .newlines)
        let msg = lines.filter { ["ERROR", "WARNING", "Can not", "Cannot", "cannot", "Permission", "No such", "E_INVALIDARG"].contains(where: $0.contains) }.prefix(4)
        throw ZError.failed(msg.isEmpty ? "7zz exit code \(status)" : msg.joined(separator: "\n"))
    }
}

final class Node {
    let name: String, path: String
    var isDir: Bool
    var size: Int64?, packed: Int64?
    var modified = "", attributes = "", crc = "", method = ""
    var encrypted = false
    var explicit = false // arşivde kendi kaydı var mı (örtük klasörlerde yok)
    var children: [Node] = []
    fileprivate var dirs: [String: Node] = [:]
    init(_ name: String, _ path: String, dir: Bool) { self.name = name; self.path = path; isDir = dir }
    func dir(_ n: String) -> Node? { dirs[n] }
    /// Klasör boyutlarını alt öğelerden hesaplar.
    fileprivate func total() {
        guard isDir else { return }
        children.forEach { $0.total() }
        size = children.reduce(0) { $0 + ($1.size ?? 0) }
        packed = children.reduce(0) { $0 + ($1.packed ?? 0) }
    }
}

final class Archive {
    let original: URL          // kullanıcının açtığı dosya
    private(set) var file: URL // 7zz'nin okuduğu dosya (tar.gz için içteki .tar)
    private(set) var type = ""
    private(set) var root = Node("", "", dir: true)
    private(set) var fileCount = 0
    var password: String?
    private var temp: URL?
    private(set) var simple = true       // tek katman, SFX değil: düzenlemeye uygun
    private(set) var stamp: String       // diskteki dosyanın kimliği; dışarıdan değişimi yakalar

    var isVolume: Bool { original.pathExtension.count == 3 && Int(original.pathExtension) != nil }

    static func stamp(_ u: URL) -> String {
        var s = stat(); guard stat(u.path, &s) == 0 else { return "" }
        return "\(s.st_ino) \(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)"
    }

    private let streams: Set<String> = ["gzip", "bzip2", "xz", "zstd", "lzma", "lzma86", "Z"]

    init(_ url: URL, password: String?, job: Job = Job()) throws {
        original = url; file = url; self.password = password; stamp = Archive.stamp(url)
        try load(job)
        let one = root.children.count == 1 ? root.children[0] : nil
        if streams.contains(type), let one, one.name.lowercased().hasSuffix(".tar") {
            let t = try makeTemp()
            try Engine.run(["x", "-y", "-bsp1", "-o" + t.path, "--", file.path], password: password, job: job)
            let inner = try FileManager.default.contentsOfDirectory(at: t, includingPropertiesForKeys: nil)
            if inner.count == 1 { temp = t; file = inner[0]; let outer = type; try load(job); type = "\(type) (\(outer))" }
        }
    }
    deinit { if let temp { try? FileManager.default.removeItem(at: temp) } }

    private func load(_ job: Job) throws {
        parse(try Engine.run(["l", "-slt", "-sccUTF-8", "--", file.path], password: password, job: job))
    }

    func parse(_ text: String) {
        let root = Node("", "", dir: true)
        var header = true, record: [String: String] = [:]
        fileCount = 0
        var types = 0
        let ext = file.pathExtension.lowercased(), base = file.deletingPathExtension().lastPathComponent
        let streamName = ["tgz", "tbz", "tbz2", "txz", "tzst"].contains(ext) ? base + ".tar" : base
        func flush() {
            defer { record = [:] }
            // bz2/xz gibi akış biçimlerinde ad yoktur; arşiv adından türetilir.
            guard !record.isEmpty, let path = record["Path"] ?? (streams.contains(type) ? streamName : nil), !path.isEmpty else { return }
            let parts = path.split(separator: "/").map(String.init)
            guard let last = parts.last else { return }
            let isDir = record["Folder"] == "+" || (record["Attributes"] ?? "").hasPrefix("D")
            var cur = root, prefix = ""
            for part in parts.dropLast() { prefix += (prefix.isEmpty ? "" : "/") + part; cur = sub(cur, part, prefix) }
            let n: Node
            if isDir { n = sub(cur, last, path) } else { n = Node(last, path, dir: false); cur.children.append(n); fileCount += 1 }
            n.explicit = true
            n.size = Int64(record["Size"] ?? ""); n.packed = Int64(record["Packed Size"] ?? "")
            n.modified = String((record["Modified"] ?? "").prefix(19))
            n.attributes = record["Attributes"] ?? record["Mode"] ?? ""
            n.crc = record["CRC"] ?? ""; n.method = record["Method"] ?? ""
            n.encrypted = record["Encrypted"] == "+"
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map({ $0.hasSuffix("\r") ? $0.dropLast() : $0 }) {
            if header {
                if line.hasPrefix("Type = ") { type = String(line.dropFirst(7)); types += 1 }
                if line.hasPrefix("Offset = ") && line != "Offset = 0" || line.hasPrefix("Embedded Stub") || line.hasPrefix("Tail Size") { simple = false }
                if line == "----------" { header = false }
                continue
            }
            if line.isEmpty { flush(); continue }
            if let r = line.range(of: " = ") ?? (line.hasSuffix(" =") ? line.index(line.endIndex, offsetBy: -2)..<line.endIndex : nil) {
                let key = String(line[..<r.lowerBound])
                if record[key] == nil { record[key] = String(line[r.upperBound...]) }
            }
        }
        flush()
        if types > 1 { simple = false }
        root.total()
        self.root = root
    }

    private func sub(_ parent: Node, _ name: String, _ path: String) -> Node {
        if let d = parent.dirs[name] { return d }
        let d = Node(name, path, dir: true)
        parent.dirs[name] = d; parent.children.append(d)
        return d
    }

    func test(job: Job) throws { try Engine.run(["t", "-bsp1", "--", file.path], password: password, job: job) }

    enum Conflict { case replace, skip, keepBoth, cancel }

    /// Önce hedefteki gizli bir ara klasöre çıkarır, sonra taşır: yarım kalan iş hedefi bozmaz.
    func extract(_ items: [String]? = nil, base: String = "", to dest: URL, job: Job = Job(),
                 onConflict: (String) -> Conflict) throws {
        let fm = FileManager.default
        let destExisted = fm.fileExists(atPath: dest.path)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let stage = dest.appendingPathComponent(".zipman-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        var ok = false
        defer {
            try? fm.removeItem(at: stage)
            if !ok && !destExisted, (try? fm.contentsOfDirectory(atPath: dest.path))?.isEmpty == true { try? fm.removeItem(at: dest) }
        }
        var args = ["x", "-y", "-bsp1", "-o" + stage.path]
        var list: URL?
        defer { if let list { try? fm.removeItem(at: list) } }
        if let items {
            let l = fm.temporaryDirectory.appendingPathComponent("zipman-list-" + UUID().uuidString)
            try items.filter { !$0.contains("\"") }.map { "\"\($0)\"" }.joined(separator: "\n").write(to: l, atomically: true, encoding: .utf8)
            list = l
            args += ["-spd", "-scsUTF-8", "-i@" + l.path]
            args += items.filter { $0.contains("\"") }.map { "-i!" + $0 } // liste dosyası tırnak içeren adı taşıyamaz // -spd: * ve ? joker değil, düz karakter
        }
        try Engine.run(args + ["--", file.path], password: password, job: job)
        quarantine(stage)
        var from = base.isEmpty ? stage : stage.appendingPathComponent(base)
        if !fm.fileExists(atPath: from.path) { from = stage }
        try merge(from, into: dest, job: job, onConflict)
        ok = true
    }

    private func kind(_ u: URL) -> mode_t? {
        var s = stat(); return lstat(u.path, &s) == 0 ? s.st_mode & S_IFMT : nil
    }

    private func merge(_ src: URL, into dst: URL, job: Job, _ ask: (String) -> Conflict) throws {
        let fm = FileManager.default
        for item in try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) {
            if job.cancelled { throw ZError.cancelled }
            var target = dst.appendingPathComponent(item.lastPathComponent)
            if let k = kind(target) { // lstat: hedefteki sembolik bağ takip edilmez
                if k == S_IFDIR && kind(item) == S_IFDIR { try merge(item, into: target, job: job, ask); continue }
                switch ask(target.lastPathComponent) {
                case .cancel: throw ZError.cancelled
                case .skip: continue
                case .replace:
                    if k == S_IFDIR { throw ZError.failed("“\(target.lastPathComponent)” is a folder and was not replaced by a file.") }
                    if rename(item.path, target.path) != 0 { throw ZError.failed(String(cString: strerror(errno))) }
                    continue
                case .keepBoth: target = Archive.free(target)
                }
            }
            try fm.moveItem(at: item, to: target)
        }
    }

    static func free(_ url: URL) -> URL {
        let ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        var i = 2, u = url
        while FileManager.default.fileExists(atPath: u.path) {
            u = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(stem) \(i)" : "\(stem) \(i).\(ext)"); i += 1
        }
        return u
    }

    /// İnternetten inen arşivin karantina işaretini çıkan dosyalara taşır; Gatekeeper devre dışı kalmasın.
    private func quarantine(_ dir: URL) {
        let name = "com.apple.quarantine"
        var buf = [UInt8](repeating: 0, count: 1024)
        let n = getxattr(original.path, name, &buf, buf.count, 0, 0)
        guard n > 0, let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return }
        for case let u as URL in e {
            if setxattr(u.path, name, buf, n, 0, XATTR_NOFOLLOW) != 0, errno == EACCES, kind(u) != S_IFLNK {
                var s = stat(); lstat(u.path, &s)
                chmod(u.path, s.st_mode | S_IWUSR); setxattr(u.path, name, buf, n, 0, XATTR_NOFOLLOW); chmod(u.path, s.st_mode)
            }
        }
    }

    private func makeTemp() throws -> URL { try Archive.tempDir() }
    static func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("ZipMan-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// "a.tar.gz" -> "a"
    static func stem(_ url: URL) -> String {
        var u = url.deletingPathExtension()
        if u.pathExtension.lowercased() == "tar" || url.pathExtension == "001" { u = u.deletingPathExtension() }
        return u.lastPathComponent
    }
    static let extensions: Set<String> = ["7z","zip","rar","tar","gz","tgz","bz2","tbz","tbz2","xz","txz","zst","tzst","iso","cab","dmg","wim","arj","lzh","lzma","cpio","rpm","deb","z","xar","pkg","vhd","vhdx","msi","001","jar","apk","ipa"]
}
