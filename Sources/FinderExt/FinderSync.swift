import Cocoa
import FinderSync

@objc(FinderSync)
final class FinderSync: FIFinderSync {
    private static let cmds = ["open", "here", "folder", "test", "add", "7z", "zip",
                               "hash:CRC32", "hash:MD5", "hash:SHA1", "hash:SHA256", "hash:SHA512", "hash:all", "hash:compare"]

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    private var items: [URL] { FIFinderSyncController.default().selectedItemURLs() ?? [] }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        guard kind == .contextualMenuForItems else { return nil }
        let all = items
        guard let first = all.first else { return nil }
        let sub = NSMenu()
        func add(_ title: String, _ tag: Int) { // Finder yalnızca tag'i korur
            let m = NSMenuItem(title: title, action: #selector(act(_:)), keyEquivalent: "")
            m.tag = tag; sub.addItem(m)
        }
        if !all.contains(where: \.hasDirectoryPath) { // her dosyada: exe, msi, iso, docx… de açılabilir
            var stem = first.deletingPathExtension()
            if stem.pathExtension.lowercased() == "tar" { stem = stem.deletingPathExtension() }
            add("Open archive", 0); add("Extract here", 1)
            add(all.count == 1 ? "Extract to “\(stem.lastPathComponent)/”" : "Extract to separate folders", 2)
            add("Test archive", 3)
        }
        let n = name(all)
        add("Add to archive…", 4); add("Compress to “\(n).7z”", 5); add("Compress to “\(n).zip”", 6)
        let hashes = NSMenu()
        for (k, t) in ["CRC-32", "MD5", "SHA-1", "SHA-256", "SHA-512", "All hashes", "Compare with…"].enumerated() {
            let m = NSMenuItem(title: t, action: #selector(act(_:)), keyEquivalent: ""); m.tag = 7 + k; hashes.addItem(m)
        }
        let h = NSMenuItem(title: "CRC / SHA", action: nil, keyEquivalent: ""); h.submenu = hashes; sub.addItem(h)
        let top = NSMenuItem(title: "ZipMan", action: nil, keyEquivalent: ""); top.submenu = sub
        let menu = NSMenu(); menu.addItem(top)
        return menu
    }

    /// Uygulamadaki Compressor.suggestedName ile aynı kural.
    private func name(_ u: [URL]) -> String {
        if u.count == 1 { return u[0].hasDirectoryPath && u[0].pathExtension != "app" ? u[0].lastPathComponent : u[0].deletingPathExtension().lastPathComponent }
        let p = u[0].deletingLastPathComponent().lastPathComponent
        return p.isEmpty || p == "/" ? "Archive" : p
    }

    @objc func act(_ m: NSMenuItem) {
        let a = items
        guard Self.cmds.indices.contains(m.tag), !a.isEmpty else { return }
        let id = UUID().uuidString
        guard let json = try? JSONEncoder().encode([Self.cmds[m.tag]] + a.map(\.path)) else { return }
        let pb = NSPasteboard(name: .init("com.zipman.request." + id))
        pb.clearContents()
        pb.setString(String(decoding: json, as: UTF8.self), forType: .string)
        NSWorkspace.shared.open(URL(string: "zipman://request/" + id)!)
    }
}
