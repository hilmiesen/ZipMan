import AppKit

/// “Arşive ekle” penceresi. Vazgeçilirse nil döner.
final class CompressDialog: NSObject {
    private let name = NSTextField(), format = NSPopUpButton(), level = NSPopUpButton(), volume = NSPopUpButton()
    private let pw1 = NSSecureTextField(), pw2 = NSSecureTextField()
    private let hide = NSButton(checkboxWithTitle: "Encrypt File Names (7z)", target: nil, action: nil)
    private static let levels = [("Store", 0), ("Fastest", 1), ("Fast", 3), ("Normal", 5), ("Maximum", 7), ("Ultra", 9)]
    private static let volumes = [("Don't Split", ""), ("10 MB", "10m"), ("25 MB", "25m"), ("100 MB", "100m"), ("700 MB", "700m"), ("1 GB", "1g"), ("4 GB (FAT32)", "4095m")]

    static func ask(_ items: [URL]) -> (String, CompressOptions)? {
        let d = CompressDialog() // format.target zayıf referans; pencere boyunca yaşamalı
        return withExtendedLifetime(d) { d.run(items) }
    }

    private func run(_ items: [URL]) -> (String, CompressOptions)? {
        let a = makeAlert(items)
        NSApp.activate(ignoringOtherApps: true)
        while a.runModal() == .alertFirstButtonReturn {
            var o = CompressOptions()
            o.format = CompressOptions.Format.allCases[format.indexOfSelectedItem]
            o.level = Self.levels[level.indexOfSelectedItem].1
            if o.supportsPassword {
                o.password = pw1.stringValue; o.hideNames = hide.state == .on
                o.volume = Self.volumes[volume.indexOfSelectedItem].1
            }
            let n = name.stringValue.trimmingCharacters(in: .whitespaces)
            var err: String?
            if n.isEmpty || n.contains("/") || n.hasPrefix(".") { err = "Enter a valid archive name." }
            else if o.supportsPassword && pw1.stringValue != pw2.stringValue { err = "The passwords do not match." }
            else if o.format == .zip && !o.password.allSatisfy(\.isASCII) { err = "ZIP passwords can only contain ASCII characters. Choose 7z instead." }
            guard let err else { return (n, o) }
            a.informativeText = "⚠️ " + err
        }
        return nil
    }

    func makeAlert(_ items: [URL]) -> NSAlert {
        name.stringValue = Compressor.suggestedName(items)
        format.addItems(withTitles: CompressOptions.Format.allCases.map(\.rawValue))
        level.addItems(withTitles: Self.levels.map(\.0)); level.selectItem(at: 3)
        volume.addItems(withTitles: Self.volumes.map(\.0))
        format.target = self; format.action = #selector(update)
        let fields: [(String, NSView)] = [("Archive Name:", name), ("Format:", format), ("Level:", level), ("Split to Volumes:", volume), ("Password:", pw1), ("Reenter Password:", pw2)]
        var rows: [[NSView]] = fields.map { [NSTextField(labelWithString: $0.0), $0.1] }
        rows.append([NSGridCell.emptyContentView, hide])
        let g = NSGridView(views: rows)
        g.column(at: 0).xPlacement = .trailing; g.rowSpacing = 8; g.rowAlignment = .firstBaseline
        [name, format, level, volume, pw1, pw2].forEach { $0.widthAnchor.constraint(equalToConstant: 240).isActive = true }
        g.frame = NSRect(origin: .zero, size: g.fittingSize)
        let a = NSAlert()
        a.messageText = "Add to Archive"
        a.informativeText = items.count == 1 ? items[0].lastPathComponent : "\(items.count) items"
        a.accessoryView = g
        a.addButton(withTitle: "Compress"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = name
        update()
        return a
    }

    @objc private func update() {
        let f = CompressOptions.Format.allCases[format.indexOfSelectedItem]
        let secure = f == .sevenZ || f == .zip
        [pw1, pw2, volume].forEach { $0.isEnabled = secure }
        hide.isEnabled = f == .sevenZ; level.isEnabled = f != .tar
    }
}

func compress(_ items: [URL], name: String, _ o: CompressOptions) {
    let dir = items[0].deletingLastPathComponent()
    Task.run("Compress", name: items.count == 1 ? items[0].lastPathComponent : "\(items.count) items", { job, _ in
        try Compressor.run(items, name: name, in: dir, o, job: job)
    }, done: { u, _ in NSWorkspace.shared.activateFileViewerSelecting([u]) })
}
