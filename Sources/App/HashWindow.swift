import AppKit

final class HashWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let results: [Hasher7z.Result]
    private let table = NSTableView(), expected = NSTextField(), verdict = NSTextField(labelWithString: "")
    private var expectedHash: String?

    init(_ r: [Hasher7z.Result], title: String, compare: Bool) {
        results = r
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 400),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "Checksums – " + title; w.delegate = self; w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 560, height: 260)
        // Tek dosyada ad zaten başlıkta yazar; File sütunu yalnızca birden fazla dosyada gerekir.
        let many = Set(r.map(\.file)).count > 1
        for (id, t, width) in [("file", "File", 190.0), ("algo", "Algorithm", 90.0), ("value", "Value", many ? 500.0 : 700.0), ("copy", "", 80.0)] where many || id != "file" {
            let c = NSTableColumn(identifier: .init(id)); c.title = t; c.width = width; table.addTableColumn(c)
        }
        table.dataSource = self; table.delegate = self; table.rowHeight = 26
        table.usesAlternatingRowBackgroundColors = true; table.style = .fullWidth
        table.columnAutoresizingStyle = .noColumnAutoresizing
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        let label = NSTextField(labelWithString: "Compare With:")
        expected.placeholderString = "Paste the expected hash here"; expected.delegate = self
        expected.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        expected.cell?.isScrollable = true; expected.cell?.wraps = false
        let all = NSButton(title: "Copy All", target: self, action: #selector(copyAll))
        verdict.font = .systemFont(ofSize: 13, weight: .semibold); verdict.lineBreakMode = .byTruncatingTail
        verdict.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let v = w.contentView!
        [scroll, label, expected, all, verdict].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; v.addSubview($0) }
        expected.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: v.topAnchor), scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: expected.topAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
            label.firstBaselineAnchor.constraint(equalTo: expected.firstBaselineAnchor),
            expected.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            expected.trailingAnchor.constraint(equalTo: all.leadingAnchor, constant: -10),
            all.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12), all.centerYAnchor.constraint(equalTo: expected.centerYAnchor),
            expected.bottomAnchor.constraint(equalTo: verdict.topAnchor, constant: -8),
            verdict.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
            verdict.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
            verdict.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -10), verdict.heightAnchor.constraint(equalToConstant: 18)])
        showNote()
        if compare { w.initialFirstResponder = expected }
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    func numberOfRows(in t: NSTableView) -> Int { results.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let r = results[row], id = c?.identifier.rawValue
        if id == "copy" {
            let b = NSButton(title: "Copy", target: self, action: #selector(copyRow(_:)))
            b.controlSize = .small; b.bezelStyle = .rounded; b.tag = row
            return b
        }
        let f = NSTextField(labelWithString: id == "file" ? r.file : id == "algo" ? r.algorithm.title : r.value)
        f.lineBreakMode = .byTruncatingMiddle
        if id == "value" { f.font = .monospacedSystemFont(ofSize: 12, weight: .regular); f.isSelectable = true; f.toolTip = r.value }
        if let e = expectedHash, r.value == e { f.textColor = .systemGreen }
        return f
    }
    private func put(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
    @objc private func copyRow(_ b: NSButton) { if results.indices.contains(b.tag) { put(results[b.tag].value) } }
    @objc private func copyAll() { put(results.map { "\($0.algorithm.title)  \($0.value)  \($0.file)" }.joined(separator: "\n")) }

    func controlTextDidChange(_ n: Notification) { compare(expected.stringValue) }
    func compare(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        expectedHash = Hasher7z.parse(t)
        if t.isEmpty { showNote() }
        else if let e = expectedHash {
            let hit = results.filter { $0.value == e }
            if let h = hit.first {
                let many = Set(results.map(\.file)).count > 1
                verdict.textColor = h.algorithm.secure ? .systemGreen : .systemOrange
                verdict.stringValue = "✓ Match: \(h.algorithm.title)" + (many ? " – " + Set(hit.map(\.file)).sorted().joined(separator: ", ") : "")
                    + (h.algorithm.secure ? "" : "  (detects accidental damage only, not tampering)")
            } else if !results.contains(where: { $0.algorithm.length == e.count }) {
                verdict.textColor = .secondaryLabelColor
                verdict.stringValue = "A hash of this type was not calculated. Use “Compare With…” or “All Hashes”."
            } else { verdict.textColor = .systemRed; verdict.stringValue = "✗ No match" }
        } else { verdict.textColor = .secondaryLabelColor; verdict.stringValue = "This is not a complete hash." }
        table.reloadData()
    }
    /// Paket hash'inin ne olduğu: internetteki indirme hash'iyle karıştırılmasın.
    private func showNote() {
        verdict.textColor = .secondaryLabelColor
        verdict.stringValue = results.contains(where: \.bundle) ? "An app is a folder: this is a fingerprint of its contents, not the hash of a download." : ""
    }
    func windowWillClose(_ n: Notification) { AppDelegate.shared.closed(self) }
}

/// ids boşsa tüm hash'ler. compare: pencere, karşılaştırma alanı odakta açılır.
func showHashes(_ urls: [URL], ids: [String] = [], compare: Bool = false) {
    let title = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
    Task.run("Checksum", name: title, { job, _ in try Hasher7z.run(urls, ids: ids, job: job) },
             done: { r, _ in AppDelegate.shared.show(HashWindow(r, title: title, compare: compare)) })
}
