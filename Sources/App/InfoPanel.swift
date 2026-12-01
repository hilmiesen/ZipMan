import AppKit
import UniformTypeIdentifiers

/// "300.022 bytes (300 KB)": tam sayı ve okunabilir karşılığı.
func sizeText(_ n: Int64?) -> String {
    guard let n else { return "—" }
    let exact = NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal) + (n == 1 ? " byte" : " bytes")
    if n < 1000 { return exact }
    let f = ByteCountFormatter(); f.countStyle = .file; f.allowsNonnumericFormatting = false // Finder ile aynı birim
    return "\(exact) (\(f.string(fromByteCount: n)))"
}

/// Sola yaslı, bölümlü bilgi sayfası.
final class InfoPanel: NSObject {
    typealias Section = [(String, String)]
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
    private let text: String
    private static var live: InfoPanel?

    init(icon: NSImage, title: String, subtitle: String, sections: [Section]) {
        text = ([title] + sections.flatMap { $0.map { "\($0.0): \($0.1)" } }).joined(separator: "\n")
        super.init()
        let image = NSImageView(image: icon); image.imageScaling = .scaleProportionallyUpOrDown
        image.widthAnchor.constraint(equalToConstant: 56).isActive = true
        image.heightAnchor.constraint(equalToConstant: 56).isActive = true
        let t = NSTextField(wrappingLabelWithString: title); t.font = .systemFont(ofSize: 16, weight: .semibold); t.maximumNumberOfLines = 2
        t.lineBreakMode = .byTruncatingMiddle; t.preferredMaxLayoutWidth = 370; t.toolTip = title
        let s = NSTextField(labelWithString: subtitle); s.textColor = .secondaryLabelColor
        let names = NSStackView(views: [t, s]); names.orientation = .vertical; names.alignment = .leading; names.spacing = 2
        let head = NSStackView(views: [image, names]); head.spacing = 14; head.alignment = .centerY

        let body = NSStackView(views: [head]); body.orientation = .vertical; body.alignment = .leading; body.spacing = 14
        for section in sections where !section.isEmpty {
            let line = NSBox(); line.boxType = .separator
            body.addArrangedSubview(line)
            line.widthAnchor.constraint(equalToConstant: 440).isActive = true
            let grid = NSGridView(views: section.map { row in
                let l = NSTextField(labelWithString: row.0); l.textColor = .secondaryLabelColor
                let v = NSTextField(wrappingLabelWithString: row.1); v.isSelectable = true
                v.preferredMaxLayoutWidth = 318; v.maximumNumberOfLines = 4; v.toolTip = row.1
                return [l, v]
            })
            grid.column(at: 0).width = 110; grid.column(at: 1).width = 318 // her bölümde aynı hiza
            grid.column(at: 0).xPlacement = .leading; grid.column(at: 1).xPlacement = .leading
            grid.rowSpacing = 6; grid.columnSpacing = 12; grid.rowAlignment = .firstBaseline
            body.addArrangedSubview(grid)
        }
        let ok = NSButton(title: "OK", target: self, action: #selector(close)); ok.keyEquivalent = "\r"
        let copy = NSButton(title: "Copy", target: self, action: #selector(copyText))
        // Esc de kapatsın.
        let esc = NSButton(title: "", target: self, action: #selector(close)); esc.keyEquivalent = "\u{1b}"; esc.isBordered = false; esc.alphaValue = 0
        esc.setAccessibilityElement(false)
        let v = panel.contentView!
        [body, ok, copy, esc].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; v.addSubview($0) }
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: v.topAnchor, constant: 20), body.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 20),
            body.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -20), body.widthAnchor.constraint(equalToConstant: 440),
            ok.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 20), ok.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -20),
            ok.widthAnchor.constraint(greaterThanOrEqualToConstant: 80), ok.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -18),
            copy.trailingAnchor.constraint(equalTo: ok.leadingAnchor, constant: -10), copy.centerYAnchor.constraint(equalTo: ok.centerYAnchor),
            copy.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            esc.leadingAnchor.constraint(equalTo: v.leadingAnchor), esc.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            esc.widthAnchor.constraint(equalToConstant: 1), esc.heightAnchor.constraint(equalToConstant: 1)])
        v.layoutSubtreeIfNeeded()
        panel.setContentSize(v.fittingSize)
        panel.initialFirstResponder = ok
    }

    func show(on w: NSWindow) {
        InfoPanel.live = self // düğmelerin hedefi zayıf referans; sayfa boyunca yaşamalı
        w.beginSheet(panel) { _ in InfoPanel.live = nil }
    }
    @objc private func close() { panel.sheetParent?.endSheet(panel) }
    @objc private func copyText() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }

    // MARK: İçerik
    private static func count(_ n: Node) -> (files: Int, dirs: Int) {
        n.children.reduce((0, 0)) { r, c in
            if !c.isDir { return (r.0 + 1, r.1) }
            let k = count(c)
            return (r.0 + k.files, r.1 + 1 + k.dirs)
        }
    }
    private static func anyEncrypted(_ n: Node) -> Bool { n.encrypted || n.children.contains(where: anyEncrypted) }
    private static func num(_ n: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal) }
    private static func ratio(_ packed: Int64, _ size: Int64) -> String { "\(Int((Double(packed) / Double(size) * 100).rounded()))% of original size" }

    static func forArchive(_ a: Archive) -> InfoPanel {
        let attrs = try? FileManager.default.attributesOfItem(atPath: a.original.resolvingSymlinksInPath().path)
        let disk = (attrs?[.size] as? NSNumber)?.int64Value, size = a.root.size ?? 0, c = count(a.root)
        var sizes: Section = [("Archive Size", sizeText(disk)), ("Unpacked Size", sizeText(size))]
        if let disk, size > 0, !a.isVolume { sizes.append(("Compression", ratio(disk, size))) }
        var general: Section = [("Type", a.type), ("Files", num(c.files)), ("Folders", num(c.dirs)),
                                ("Encrypted", anyEncrypted(a.root) ? "Yes" : "No"), ("Editable", a.readOnlyReason.map { "No – " + $0 } ?? "Yes")]
        if let d = attrs?[.modificationDate] as? Date { general.append(("Modified", DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .medium))) }
        general.append(("Location", a.original.deletingLastPathComponent().path))
        return InfoPanel(icon: NSWorkspace.shared.icon(forFile: a.original.path), title: a.original.lastPathComponent, subtitle: "Archive", sections: [sizes, general])
    }

    static func forItems(_ s: [Node]) -> InfoPanel {
        if s.count == 1 {
            let n = s[0]
            var sizes: Section = [("Size", sizeText(n.size))]
            if let p = n.packed, p > 0 || n.size == 0 {
                sizes.append(("Packed Size", sizeText(p) + (p > (n.size ?? 0) + 1024 ? " – shared by a solid block" : "")))
                if let z = n.size, z > 0, p <= z { sizes.append(("Compression", ratio(p, z))) }
            }
            var g: Section = []
            if n.isDir { let c = count(n); g += [("Files", num(c.files)), ("Folders", num(c.dirs))] }
            for (k, v) in [("Modified", n.modified), ("Attributes", n.attributes), ("CRC", n.crc), ("Method", n.method)] where !v.isEmpty { g.append((k, v)) }
            g += [("Encrypted", anyEncrypted(n) ? "Yes" : "No"), ("Path", n.path)]
            let type: UTType = n.isDir ? .folder : UTType(filenameExtension: (n.name as NSString).pathExtension) ?? .data
            return InfoPanel(icon: NSWorkspace.shared.icon(for: type), title: n.name, subtitle: n.isDir ? "Folder" : type.localizedDescription?.capitalized ?? "File", sections: [sizes, g])
        }
        let files = s.reduce(0) { $0 + ($1.isDir ? count($1).files : 1) }, dirs = s.reduce(0) { $0 + ($1.isDir ? 1 + count($1).dirs : 0) }
        return InfoPanel(icon: NSImage(named: NSImage.multipleDocumentsName) ?? NSImage(), title: "\(s.count) items", subtitle: "Selection",
                         sections: [[("Total Size", sizeText(s.reduce(0) { $0 + ($1.size ?? 0) }))],
                                    [("Files", num(files)), ("Folders", num(dirs)), ("Encrypted", s.contains(where: anyEncrypted) ? "Yes" : "No")]])
    }
}
