import Foundation
import CryptoKit

/// GitHub sürümlerini denetler. Ağa yalnızca `fetch` çıkar; kalanı saf mantıktır.
struct Update: Equatable {
    let version: String, file: String, url: URL, size: Int, sha256: String

    static let feed = URL(string: "https://api.github.com/repos/hilmiesen/ZipMan/releases?per_page=30")!
    static let downloads = "https://github.com/hilmiesen/ZipMan/releases/download/"
    static let maxSize = 200_000_000

    /// "1.2.3" ya da "v1.2.3"; başka biçim kabul edilmez.
    static func parts(_ s: String) -> [Int]? {
        let p = (s.hasPrefix("v") ? String(s.dropFirst()) : s).split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 3, p.allSatisfy({ !$0.isEmpty && $0.count < 7 && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return p.map { Int($0)! }
    }
    static func newer(_ a: String, than b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return false }
        return y.lexicographicallyPrecedes(x)
    }

    private struct Release: Decodable { let tag_name: String, draft: Bool, body: String?, assets: [Asset] }
    private struct Asset: Decodable { let name: String, size: Int, digest: String?, browser_download_url: String }

    /// `current` sürümünden yeni en yüksek sürüm. SHA-256'sı GitHub'da ve sürüm notunda aynı olmayan sürüm önerilmez.
    static func latest(_ json: Data, current: String) throws -> Update? {
        var best: Update?
        for r in try JSONDecoder().decode([Release].self, from: json) where !r.draft && newer(r.tag_name, than: best?.version ?? current) {
            let v = parts(r.tag_name)!.map(String.init).joined(separator: "."), name = "ZipMan-\(v).dmg"
            guard let a = r.assets.first(where: { $0.name == name }), a.size > 0, a.size <= maxSize,
                  a.browser_download_url == downloads + r.tag_name + "/" + name, let u = URL(string: a.browser_download_url),
                  let d = a.digest?.lowercased(), d.hasPrefix("sha256:") else { continue }
            let h = String(d.dropFirst(7))
            guard h.count == 64, h.allSatisfy({ $0.isASCII && $0.isHexDigit }), r.body?.lowercased().contains(h) == true else { continue }
            best = Update(version: v, file: name, url: u, size: a.size, sha256: h)
        }
        return best
    }

    func verify(_ d: Data) throws {
        let h = SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
        guard d.count == size, h == sha256 else { throw ZError.failed("The download does not match its published SHA-256. It was not saved.") }
    }

    /// Doğrulanan veriyi karantina işaretiyle yazar. İşaret konamazsa dosya hedefe hiç taşınmaz.
    func save(_ d: Data, to dest: URL) throws {
        try verify(d)
        let fm = FileManager.default
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(".zipman-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        try d.write(to: tmp, options: .withoutOverwriting)
        let q = Array(String(format: "0081;%08x;ZipMan;%@", Int(Date().timeIntervalSince1970), UUID().uuidString).utf8)
        guard setxattr(tmp.path, "com.apple.quarantine", q, q.count, 0, 0) == 0, getxattr(tmp.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
        else { throw ZError.failed("The download could not be marked as quarantined. It was not saved.") }
        guard rename(tmp.path, dest.path) == 0 else { throw ZError.failed("The download could not be saved: \(String(cString: strerror(errno)))") }
    }

    /// Çerez, önbellek ve kimlik bilgisi kullanmaz. Arka plan kuyruğunda çağrılır.
    static func fetch(_ url: URL, limit: Int, timeout: TimeInterval, job: Job = Job()) throws -> Data {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForResource = timeout; c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never
        c.urlCache = nil; c.urlCredentialStorage = nil; c.httpAdditionalHeaders = ["User-Agent": "ZipMan", "Accept-Language": "en"]
        let s = URLSession(configuration: c); defer { s.invalidateAndCancel() }
        let sem = DispatchSemaphore(value: 0)
        var out: Data?, failure: Error?, code = 0
        let t = s.dataTask(with: url) { d, r, e in
            out = d; failure = e; code = (r as? HTTPURLResponse)?.statusCode ?? 0; sem.signal()
        }
        t.resume()
        while sem.wait(timeout: .now() + 0.1) == .timedOut {
            if job.cancelled { t.cancel(); throw ZError.cancelled }
            if t.countOfBytesReceived > Int64(limit) { t.cancel(); throw ZError.failed("The server sent more data than expected.") }
            job.onProgress?(Int(min(100, t.countOfBytesReceived * 100 / Int64(max(limit, 1)))))
        }
        if let failure { throw failure }
        guard code == 200, let out, out.count <= limit else { throw ZError.failed("GitHub could not be reached (status \(code)).") }
        return out
    }
}
