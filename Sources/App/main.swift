import AppKit
import FinderSync
import UniformTypeIdentifiers

// MARK: - Ortak yardımcılar

func alert(_ title: String, _ text: String = "", buttons: [String] = ["OK"], style: NSAlert.Style = .informational) -> Int {
    let a = NSAlert(); a.messageText = title; a.informativeText = text; a.alertStyle = style
    buttons.forEach { a.addButton(withTitle: $0) }
    NSApp.activate(ignoringOtherApps: true)
    return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
}

/// Gizlilik engelinde ilgili ayar sayfasını açan düğme de gösterir.
func showFailure(_ title: String, _ e: Error) {
    var denied = Engine.isPrivacyBlock(e)
    if case ZError.accessDenied = e { denied = true }
    if !denied { _ = alert(title, e.localizedDescription, style: .warning); return }
    if alert("ZipMan needs permission", ZError.accessDenied.localizedDescription, buttons: ["Open Privacy Settings", "Cancel"], style: .warning) == 0 {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
    }
}

func askPassword(_ name: String, wrong: Bool) -> String? {
    let a = NSAlert()
    a.messageText = wrong ? "Wrong password, try again" : "Password Required"
    a.informativeText = name
    let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    a.accessoryView = f
    a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = f
    NSApp.activate(ignoringOtherApps: true)
    return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
}

func conflictAsker() -> (String) -> Archive.Conflict {
    var always: Archive.Conflict?
    return { name in
        if let always { return always }
        return DispatchQueue.main.sync {
            let a = NSAlert()
            a.messageText = "“\(name)” already exists"
            a.informativeText = "The destination already contains an item with this name."
            ["Keep Both", "Replace", "Skip", "Cancel"].forEach { a.addButton(withTitle: $0) }
            a.showsSuppressionButton = true; a.suppressionButton?.title = "Apply to All"
            NSApp.activate(ignoringOtherApps: true)
            let r = a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            let c: Archive.Conflict = [.keepBoth, .replace, .skip, .cancel][min(max(r, 0), 3)]
            if a.suppressionButton?.state == .on { always = c }
            return c
        }
    }
}

/// İlerleme penceresiyle arka planda çalıştırır; şifre gerekirse sorup yineler.
final class Task: NSObject {
    private static var live: Set<Task> = []
    static var busy: Bool { !live.isEmpty }
    private let job = Job()
    private let bar = NSProgressIndicator()
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 110), styleMask: [.titled], backing: .buffered, defer: false)
    private var finished = false

    static func run<T>(_ title: String, name: String, password: String? = nil, on parent: NSWindow? = nil,
                       _ work: @escaping (Job, String?) throws -> T, done: @escaping (T, String?) -> Void,
                       failed: @escaping () -> Void = {}) {
        let t = Task(); live.insert(t); t.build(title, name, parent)
        t.job.onProgress = { n in DispatchQueue.main.async { t.bar.isIndeterminate = false; t.bar.doubleValue = Double(n) } }
        func attempt(_ pw: String?) {
            DispatchQueue.global(qos: .userInitiated).async {
                let r = Result { try work(t.job, pw) }
                DispatchQueue.main.async {
                    switch r {
                    case .success(let v): t.close(); done(v, pw)
                    case .failure(let e):
                        switch e as? ZError {
                        case .passwordRequired, .wrongPassword:
                            var wrong = false
                            if case .wrongPassword? = e as? ZError { wrong = true }
                            t.panel.orderOut(nil)
                            if let p = askPassword(name, wrong: wrong) { t.show(); attempt(p) } else { t.close(); failed() }
                        case .cancelled: t.close(); failed()
                        default: t.close(); showFailure(title + " failed", e); failed()
                        }
                    }
                }
            }
        }
        attempt(password)
    }

    private weak var parent: NSWindow?
    private func build(_ title: String, _ name: String, _ parent: NSWindow?) {
        self.parent = parent
        let label = NSTextField(labelWithString: "\(title): \(name)")
        label.frame = NSRect(x: 20, y: 76, width: 340, height: 18); label.lineBreakMode = .byTruncatingMiddle
        bar.frame = NSRect(x: 20, y: 48, width: 340, height: 20); bar.startAnimation(nil)
        let b = NSButton(title: "Cancel", target: self, action: #selector(cancel)); b.frame = NSRect(x: 270, y: 10, width: 94, height: 30); b.keyEquivalent = "\u{1b}"
        [label, bar, b].forEach { panel.contentView!.addSubview($0) }
        panel.title = title; panel.isReleasedWhenClosed = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.show() } // kısa işlerde yanıp sönmesin
    }
    private func show() {
        guard !finished else { return }
        if let p = parent { panel.setFrameOrigin(NSPoint(x: p.frame.midX - 190, y: p.frame.midY)) } else { panel.center() }
        panel.orderFront(nil)
    }
    private func close() { finished = true; panel.close(); Task.live.remove(self); AppDelegate.shared.quitIfIdle() }
    @objc private func cancel() { job.cancel() }
}

func extractAll(_ urls: [URL], toFolder: Bool) {
    for u in urls {
        let parent = u.deletingLastPathComponent()
        let dest = toFolder ? parent.appendingPathComponent(Archive.stem(u)) : parent
        let target = toFolder && FileManager.default.fileExists(atPath: dest.path) ? Archive.free(dest) : dest
        Task.run("Extract", name: u.lastPathComponent, { job, pw in
            try Archive(u, password: pw, job: job).extract(to: target, job: job, onConflict: conflictAsker())
        }, done: { _, _ in if toFolder { NSWorkspace.shared.activateFileViewerSelecting([target]) } })
    }
}

func testAll(_ urls: [URL]) {
    for u in urls {
        Task.run("Test", name: u.lastPathComponent, { job, pw in
            let a = try Archive(u, password: pw, job: job)
            try a.test(job: job)
            return a.fileCount
        }, done: { n, _ in _ = alert("Archive Is OK", "\(u.lastPathComponent)\n\(n) files tested, no errors.") })
    }
}

// MARK: - Arşiv penceresi

final class FileTable: NSTableView {
    var onOpen: (() -> Void)?, onUp: (() -> Void)?, onDelete: (() -> Void)?, onRename: (() -> Void)?
    /// Sağ tıklanan satır seçili değilse seçilir; eylemler hep görünen seçime uygulanır.
    override func menu(for e: NSEvent) -> NSMenu? {
        let r = row(at: convert(e.locationInWindow, from: nil))
        if r >= 0, !selectedRowIndexes.contains(r) { selectRowIndexes([r], byExtendingSelection: false) }
        return super.menu(for: e)
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 36, 76: onOpen?()                 // Return
        case 51 where e.modifierFlags.contains(.command), 117: onDelete?() // ⌘⌫ veya Fn+⌫
        case 120: onRename?()                  // F2
        case 51: onUp?()                       // Backspace
        case 125 where e.modifierFlags.contains(.command): onOpen?()
        case 126 where e.modifierFlags.contains(.command): onUp?()
        default: super.keyDown(with: e)
        }
    }
}

final class ArchiveWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate,
                           NSToolbarDelegate, NSFilePromiseProviderDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    private var archive: Archive
    private var editing = false
    private struct Opened { let url: URL, path: String; var stamp: String }
    private var opened: [Opened] = [] // düzenlenmek üzere açılmış geçici dosyalar
    private var cwd: Node
    private var stack: [Node] = []
    private var rows: [Node] = []
    private let table = FileTable()
    private let pathField = NSTextField()
    private let status = NSTextField(labelWithString: "")
    private var temp: URL?
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; return q }()
    private static let columns: [(String, String, CGFloat)] = [
        ("name", "Name", 280), ("size", "Size", 90), ("packed", "Packed Size", 100), ("modified", "Modified", 150),
        ("attributes", "Attributes", 100), ("crc", "CRC", 80), ("method", "Method", 130)]

    init(_ a: Archive) {
        archive = a; cwd = a.root
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = a.original.lastPathComponent; w.representedURL = a.original
        w.delegate = self; w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 520, height: 260)
        buildUI(w)
        w.center()
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI(_ w: NSWindow) {
        let tb = NSToolbar(identifier: "archive"); tb.delegate = self; tb.displayMode = .iconAndLabel
        w.toolbar = tb; w.toolbarStyle = .expanded
        let up = NSButton(image: NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Parent folder")!, target: self, action: #selector(goUp))
        up.widthAnchor.constraint(equalToConstant: 40).isActive = true
        up.toolTip = "Parent folder (⌫)"
        pathField.isEditable = false; pathField.isSelectable = true; pathField.lineBreakMode = .byTruncatingMiddle
        for (id, title, width) in Self.columns {
            let c = NSTableColumn(identifier: .init(id)); c.title = title; c.width = width
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            if id == "size" || id == "packed" { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.dataSource = self; table.delegate = self; table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true; table.rowHeight = 22; table.style = .fullWidth
        table.target = self; table.doubleAction = #selector(openSelected)
        table.onOpen = { [weak self] in self?.openSelected() }; table.onUp = { [weak self] in self?.goUp() }
        table.onDelete = { [weak self] in self?.deleteSelected() }; table.onRename = { [weak self] in self?.renameSelected() }
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        let m = NSMenu()
        m.addItem(withTitle: "Open", action: #selector(openSelected), keyEquivalent: "")
        m.addItem(withTitle: "Open Inside", action: #selector(openInside), keyEquivalent: "")
        m.addItem(withTitle: "Extract…", action: #selector(extractTo), keyEquivalent: "")
        m.addItem(withTitle: "Checksums…", action: #selector(hashSelected), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Add Files…", action: #selector(addFiles), keyEquivalent: "")
        m.addItem(withTitle: "Rename…", action: #selector(renameSelected), keyEquivalent: "")
        m.addItem(withTitle: "Delete…", action: #selector(deleteSelected), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Properties", action: #selector(info), keyEquivalent: "")
        m.items.forEach { $0.target = self }
        table.menu = m
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        status.lineBreakMode = .byTruncatingTail; status.textColor = .secondaryLabelColor
        let v = w.contentView!
        [up, pathField, scroll, status].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; v.addSubview($0) }
        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            up.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 8), up.topAnchor.constraint(equalTo: v.topAnchor, constant: 6),
            pathField.leadingAnchor.constraint(equalTo: up.trailingAnchor, constant: 8), pathField.centerYAnchor.constraint(equalTo: up.centerYAnchor),
            pathField.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: up.bottomAnchor, constant: 6), scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -4),
            status.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10), status.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -5)])
        w.initialFirstResponder = table
    }

    // MARK: Araç çubuğu
    private static let items: [(String, String, String, Selector)] = [
        ("add", "Add", "plus.circle.fill", #selector(addFiles)),
        ("extract", "Extract", "square.and.arrow.up.on.square.fill", #selector(extractTo)),
        ("test", "Test", "checkmark.shield.fill", #selector(test)),
        ("open", "Open", "eye.fill", #selector(openSelected)),
        ("delete", "Delete", "trash.fill", #selector(deleteSelected)),
        ("info", "Info", "info.circle.fill", #selector(info))]
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { Self.items.map { .init($0.0) } }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        guard let d = Self.items.first(where: { $0.0 == id.rawValue }) else { return nil }
        let i = NSToolbarItem(itemIdentifier: id); i.label = d.1
        i.image = Self.icon(id.rawValue, d.2, d.1); i.target = self; i.action = d.3
        return i
    }
    private static let colors: [String: [NSColor]] = [
        "add": [.white, .systemGreen], "extract": [.systemBlue], "test": [.white, .systemOrange],
        "open": [.systemPurple], "delete": [.systemRed], "info": [.white, .systemBlue]]
    /// Renkli simge. Bitmap olarak çizilir; araç çubuğu şablon simgeleri tek renge çevirdiği için.
    private static func icon(_ id: String, _ symbol: String, _ label: String) -> NSImage? {
        let c = NSImage.SymbolConfiguration(pointSize: 22, weight: .medium).applying(.init(paletteColors: colors[id] ?? [.labelColor]))
        guard let s = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(c) else { return nil }
        let img = NSImage(size: s.size, flipped: false) { s.draw(in: $0); return true }
        img.isTemplate = false; img.accessibilityDescription = label
        return img
    }
    private func valid(_ a: Selector?) -> Bool {
        if a == #selector(addFiles) { return !editing && archive.readOnlyReason == nil }
        if a == #selector(deleteSelected) { return !editing && !selection.isEmpty && archive.readOnlyReason == nil }
        if a == #selector(renameSelected) { return !editing && selection.count == 1 && archive.readOnlyReason == nil }
        if a == #selector(openInside) { return selection.count == 1 && !selection[0].isDir }
        if a == #selector(hashSelected) { return !selection.isEmpty }
        return a == #selector(openSelected) ? !selection.isEmpty : a == #selector(goUp) ? !stack.isEmpty : true
    }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { valid(i.action) }
    func validateToolbarItem(_ i: NSToolbarItem) -> Bool { valid(i.action) }

    // MARK: Liste
    private var selection: [Node] { table.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0] } }
    private func reload(select: Node? = nil) {
        let d = table.sortDescriptors.first; let asc = d?.ascending ?? true
        func text(_ n: Node) -> String { value(n, d?.key ?? "name") }
        rows = cwd.children.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir } // klasörler hep üstte
            switch d?.key {
            case "size": return asc ? (a.size ?? 0) < (b.size ?? 0) : (a.size ?? 0) > (b.size ?? 0)
            case "packed": return asc ? (a.packed ?? 0) < (b.packed ?? 0) : (a.packed ?? 0) > (b.packed ?? 0)
            default: let r = text(a).localizedStandardCompare(text(b)); return r == (asc ? .orderedAscending : .orderedDescending)
            }
        }
        table.reloadData()
        pathField.stringValue = archive.original.path + (cwd.path.isEmpty ? "" : "/" + cwd.path)
        // Arşiv veya klasör açılınca hiçbir öğe seçili gelmez; yalnızca istenen öğe (ör. üst klasöre dönünce) seçilir.
        if let i = select.flatMap({ s in rows.firstIndex { $0 === s } }) {
            table.selectRowIndexes([i], byExtendingSelection: false); table.scrollRowToVisible(i)
        } else { table.deselectAll(nil); if !rows.isEmpty { table.scrollRowToVisible(0) } }
        updateStatus()
    }
    private func updateStatus() {
        let s = table.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0] }
        let total = s.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        status.stringValue = "\(s.count) / \(rows.count) items selected   ·   \(fmt(total)) bytes   ·   Type: \(archive.type)   ·   \(archive.fileCount) files total" + (archive.readOnlyReason == nil ? "" : "   ·   Read-only")
    }
    private func fmt(_ n: Int64?) -> String { n.map { NumberFormatter.localizedString(from: NSNumber(value: $0), number: .decimal) } ?? "" }
    private func value(_ n: Node, _ key: String) -> String {
        switch key {
        case "name": return n.name + (n.encrypted ? " 🔒" : "")
        case "size": return fmt(n.size)
        case "packed": return fmt(n.packed)
        case "modified": return n.modified
        case "attributes": return n.attributes
        case "crc": return n.crc
        default: return n.method
        }
    }
    func numberOfRows(in t: NSTableView) -> Int { rows.count }
    func tableViewSelectionDidChange(_ n: Notification) { updateStatus() }
    func tableView(_ t: NSTableView, sortDescriptorsDidChange o: [NSSortDescriptor]) { reload() }
    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let col else { return nil }
        let n = rows[row], id = col.identifier
        let cell = t.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? makeCell(id)
        cell.textField?.stringValue = value(n, id.rawValue)
        if id.rawValue == "name" {
            cell.imageView?.image = NSWorkspace.shared.icon(for: n.isDir ? .folder : UTType(filenameExtension: (n.name as NSString).pathExtension) ?? .data)
        }
        return cell
    }
    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let c = NSTableCellView(); c.identifier = id
        let f = NSTextField(labelWithString: ""); f.lineBreakMode = .byTruncatingMiddle; f.translatesAutoresizingMaskIntoConstraints = false
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        c.addSubview(f); c.textField = f
        var lead = c.leadingAnchor
        if id.rawValue == "name" {
            let i = NSImageView(); i.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(i); c.imageView = i
            NSLayoutConstraint.activate([i.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2), i.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                                         i.widthAnchor.constraint(equalToConstant: 16), i.heightAnchor.constraint(equalToConstant: 16)])
            lead = i.trailingAnchor
        } else if id.rawValue == "size" || id.rawValue == "packed" {
            f.alignment = .right; f.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        }
        NSLayoutConstraint.activate([f.leadingAnchor.constraint(equalTo: lead, constant: 4), f.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                                     f.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
        return c
    }

    // MARK: Eylemler
    @objc func goUp() { guard let p = stack.popLast() else { return }; let old = cwd; cwd = p; reload(select: old) }

    @objc func openSelected() { open(inside: false) }
    /// Uzantısı ne olursa olsun dosyayı arşiv gibi açar (exe, msi, docx…).
    @objc func openInside() { open(inside: true) }
    private func launch(_ f: URL, _ inside: Bool) {
        if inside || Archive.extensions.contains(f.pathExtension.lowercased()) { AppDelegate.shared.open(f) } else { NSWorkspace.shared.open(f) }
    }
    private func open(inside: Bool) {
        let s = selection
        guard let n = s.first, s.count == 1 else { return }
        if n.isDir { stack.append(cwd); cwd = n; reload(); return }
        do {
            let t = try temp ?? Archive.tempDir(); temp = t
            let dir = t.appendingPathComponent(UUID().uuidString)
            let a = archive, base = cwd.path
            // Aynı dosya zaten açıksa yeni kopya çıkarma: yapılan değişiklikler gözden kaçmasın.
            if let o = opened.first(where: { $0.path == n.path }), FileManager.default.fileExists(atPath: o.url.path) {
                launch(o.url, inside)
                return
            }
            Task.run("Open", name: n.name, password: a.password, on: window, { job, pw in
                a.password = pw
                try a.extract([n.path], base: base, to: dir, job: job, onConflict: { _ in .replace })
            }, done: { _, _ in
                guard let f = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first else { return }
                self.opened.append(Opened(url: f, path: n.path, stamp: Archive.stamp(f)))
                self.launch(f, inside)
            })
        } catch { _ = alert("Could not open", error.localizedDescription, style: .warning) }
    }

    /// Seçili öğeleri geçici olarak çıkarıp hash'ler.
    @objc func hashSelected() {
        let s = selection
        guard !s.isEmpty else { return }
        let a = archive, base = cwd.path, title = s.count == 1 ? s[0].name : "\(s.count) items"
        Task.run("Checksum", name: title, password: a.password, on: window, { job, pw -> [Hasher7z.Result] in
            a.password = pw
            let t = try Archive.tempDir(); defer { try? FileManager.default.removeItem(at: t) }
            try a.extract(s.map(\.path), base: base, to: t, job: job, onConflict: { _ in .replace })
            return try Hasher7z.run(try FileManager.default.contentsOfDirectory(at: t, includingPropertiesForKeys: nil), job: job)
        }, done: { r, _ in AppDelegate.shared.show(HashWindow(r, title: title, compare: false)) })
    }

    @objc func extractTo() {
        let s = selection.isEmpty ? rows : selection
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.prompt = "Extract"; p.message = "Choose where to extract \(s.count) item(s)"
        p.directoryURL = archive.original.deletingLastPathComponent()
        p.beginSheetModal(for: window!) { [self] r in
            guard r == .OK, let dest = p.url else { return }
            let a = archive, base = cwd.path
            let ask = conflictAsker()
            Task.run("Extract", name: a.original.lastPathComponent, password: a.password, on: window, { job, pw in
                a.password = pw
                try a.extract(s.map(\.path), base: base, to: dest, job: job, onConflict: ask)
            }, done: { _, _ in NSWorkspace.shared.activateFileViewerSelecting(s.map { dest.appendingPathComponent($0.name) }) })
        }
    }

    @objc func test() {
        let a = archive
        Task.run("Test", name: a.original.lastPathComponent, password: a.password, on: window, { job, pw in a.password = pw; try a.test(job: job) },
                 done: { _, _ in _ = alert("Archive Is OK", "\(a.fileCount) files tested, no errors.") })
    }

    @objc func info() {
        guard let w = window, w.attachedSheet == nil else { return }
        let s = selection
        (s.isEmpty ? InfoPanel.forArchive(archive) : InfoPanel.forItems(s)).show(on: w)
    }

    // MARK: Finder'a sürükleme
    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let n = rows[row]
        let type: UTType = n.isDir ? .folder : UTType(filenameExtension: (n.name as NSString).pathExtension) ?? .data
        let p = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        p.userInfo = [n, cwd.path] as [Any]
        return p
    }
    func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { queue }
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType t: String) -> String { ((p.userInfo as? [Any])?[0] as? Node)?.name ?? "file" }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler done: @escaping (Error?) -> Void) {
        guard let i = p.userInfo as? [Any], let n = i[0] as? Node, let base = i[1] as? String else { return done(ZError.cancelled) }
        do {
            let t = try Archive.tempDir(); defer { try? FileManager.default.removeItem(at: t) }
            while true {
                do { try archive.extract([n.path], base: base, to: t, onConflict: { _ in .replace }); break }
                catch let e as ZError {
                    var wrong = false
                    switch e { case .passwordRequired: break; case .wrongPassword: wrong = true; default: throw e }
                    guard let pw = DispatchQueue.main.sync(execute: { askPassword(archive.original.lastPathComponent, wrong: wrong) }) else { throw ZError.cancelled }
                    archive.password = pw
                }
            }
            guard let f = try FileManager.default.contentsOfDirectory(at: t, includingPropertiesForKeys: nil).first else { throw ZError.failed("The item could not be extracted") }
            try FileManager.default.moveItem(at: f, to: url)
            done(nil)
        } catch {
            done(error)
            if case ZError.cancelled = error { return }
            DispatchQueue.main.async { showFailure("Extract failed", error) }
        }
    }

    // MARK: Düzenleme
    private func edit(_ title: String, _ e: Archive.Edit, select: String? = nil, done: @escaping (Bool) -> Void = { _ in }) {
        if editing { NSSound.beep(); return done(false) }
        if let r = archive.readOnlyReason { _ = alert("The archive cannot be edited", r, style: .warning); return done(false) }
        editing = true
        let a = archive
        Task.run(title, name: a.original.lastPathComponent, password: a.password, on: window, { job, pw in
            a.password = pw
            return try a.apply(e, job: job)
        }, done: { [self] new, _ in
            editing = false; show(new, select: select); done(true)
        }, failed: { [self] in editing = false; done(false) })
    }
    /// Yeni arşivi aynı klasörde kalarak gösterir.
    private func show(_ new: Archive, select: String?) {
        archive = new
        var path = cwd.path
        while !path.isEmpty, new.node(path)?.isDir != true { path = path.split(separator: "/").dropLast().joined(separator: "/") }
        stack = []; cwd = new.root
        for p in path.split(separator: "/") { if let d = cwd.dir(String(p)) { stack.append(cwd); cwd = d } }
        reload(select: select.flatMap { new.node($0) })
    }
    private func join(_ base: String, _ name: String) -> String { base.isEmpty ? name : base + "/" + name }

    private func add(_ urls: [URL], into base: String) {
        let clash = urls.filter { archive.node(join(base, $0.lastPathComponent)) != nil }.map(\.lastPathComponent)
        if !clash.isEmpty, alert("The archive already contains items with these names", clash.prefix(8).joined(separator: "\n") + "\n\nFiles with the same name will be replaced.",
                                 buttons: ["Cancel", "Replace"], style: .warning) != 1 { return }
        edit("Add", .add(urls, into: base), select: urls.first.map { join(base, $0.lastPathComponent) })
    }
    @objc func addFiles() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.allowsMultipleSelection = true; p.prompt = "Add"
        let base = cwd.path
        p.beginSheetModal(for: window!) { r in if r == .OK { p.orderOut(nil); self.add(p.urls, into: base) } }
    }
    @objc func deleteSelected() {
        guard valid(#selector(deleteSelected)) else { NSSound.beep(); return }
        let s = selection
        guard alert(s.count == 1 ? "Delete “\(s[0].name)” from the archive?" : "Delete \(s.count) items from the archive?", "This cannot be undone.",
                    buttons: ["Cancel", "Delete"], style: .warning) == 1 else { return }
        edit("Delete", .delete(s.map(\.path)))
    }
    @objc func renameSelected() {
        guard valid(#selector(renameSelected)), let n = selection.first else { NSSound.beep(); return }
        let a = NSAlert(); a.messageText = "Rename"; a.informativeText = n.path
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); f.stringValue = n.name; a.accessoryView = f
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn, f.stringValue != n.name else { return }
        let new = join(cwd.path, f.stringValue)
        edit("Rename", .rename(n.path, to: f.stringValue), select: new) { [self] ok in
            guard ok else { return } // açık geçici dosyalar yeni yola bağlansın
            opened = opened.map { o in
                o.path == n.path || o.path.hasPrefix(n.path + "/") ? Opened(url: o.url, path: new + o.path.dropFirst(n.path.count), stamp: o.stamp) : o
            }
        }
    }

    // Finder'dan bırakma
    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        if (info.draggingSource as? NSTableView) === table || !valid(#selector(addFiles)) { return [] }
        if op == .on, row >= 0, row < rows.count, rows[row].isDir { return .copy } // klasörün üstüne
        t.setDropRow(-1, dropOperation: .on)
        return .copy
    }
    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let base = row >= 0 && row < rows.count && rows[row].isDir ? rows[row].path : cwd.path
        DispatchQueue.main.async { self.add(urls, into: base) } // Finder beklemesin
        return true
    }

    // MARK: Açılan dosyaların geri yazılması
    private var changed: [Opened] {
        opened.filter { let s = Archive.stamp($0.url); return !s.isEmpty && s != $0.stamp }
    }
    var hasChanges: Bool { !changed.isEmpty }
    private func mark(_ o: Opened, _ stamp: String) { if let i = opened.firstIndex(where: { $0.url == o.url }) { opened[i].stamp = stamp } }

    private var asking = false
    /// Uygulamaya dönülünce değişen dosyaları sırayla sorar.
    func checkChanges() {
        guard !asking, !editing, window?.attachedSheet == nil, let o = changed.first else { return }
        asking = true
        let name = o.url.lastPathComponent, ro = archive.readOnlyReason, gone = archive.node(o.path)?.isDir != false
        let r: Int
        if ro != nil || gone {
            r = alert("“\(name)” was modified", (ro ?? "The file is no longer in the archive.") + " You can save a copy so your changes are not lost.", buttons: ["Save a Copy…", "Not Now"])
            if r == 0 { saveCopy(o) } else { postponed.insert(o.url.path + Archive.stamp(o.url)) }
            asking = false
            return
        }
        // Aynı sürüm için "Şimdi Değil" dendiyse yeniden sorma; kapatırken sorulur.
        if postponed.contains(o.url.path + Archive.stamp(o.url)) { asking = false; return }
        r = alert("“\(name)” was modified", "Update it in the archive?\n\(archive.original.lastPathComponent)", buttons: ["Update", "Not Now"])
        if r != 0 { postponed.insert(o.url.path + Archive.stamp(o.url)); asking = false; return }
        let s = Archive.stamp(o.url)
        edit("Update", .replace(o.path, with: o.url), select: o.path) { [self] ok in
            asking = false
            if ok { mark(o, s); checkChanges() } else { postponed.insert(o.url.path + s) }
        }
    }
    private var postponed: Set<String> = []
    private func saveCopy(_ o: Opened) {
        let p = NSSavePanel(); p.nameFieldStringValue = o.url.lastPathComponent
        p.directoryURL = archive.original.deletingLastPathComponent()
        guard p.runModal() == .OK, let u = p.url else { postponed.insert(o.url.path + Archive.stamp(o.url)); return }
        do {
            let data = try Data(contentsOf: o.url, options: .mappedIfSafe)
            try data.write(to: u, options: .atomic) // NSSavePanel üzerine yazmayı zaten onaylattı
            mark(o, Archive.stamp(o.url))
        } catch { _ = alert("Could not save", error.localizedDescription, style: .warning) }
    }

    func windowShouldClose(_ w: NSWindow) -> Bool { canClose() }
    /// Kaydedilmemiş değişiklik varken pencere sessizce kapanmaz (geçici kopyalar silinir).
    func canClose() -> Bool {
        if editing { _ = alert("The archive is being updated", "You can close it when the operation finishes."); return false }
        if let temp, AppDelegate.shared.hasWindow(under: temp) {
            _ = alert("Close the inner archive first", "An archive opened from inside this one still has a window."); return false
        }
        let c = changed
        guard !c.isEmpty else { return true }
        let r = alert("Some changes have not been saved to the archive", c.map(\.url.lastPathComponent).joined(separator: "\n"),
                      buttons: ["Go Back and Update", "Cancel", "Discard Changes"], style: .warning)
        if r == 0 { postponed = []; DispatchQueue.main.async { self.checkChanges() } }
        return r == 2
    }
    var original: URL { archive.original }

    func windowDidBecomeKey(_ n: Notification) { DispatchQueue.main.async { self.checkChanges() } }
    func cleanup() { if let temp { try? FileManager.default.removeItem(at: temp) } }
    func windowWillClose(_ n: Notification) {
        cleanup()
        AppDelegate.shared.closed(self)
    }
}

// MARK: - Uygulama

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let shared = AppDelegate()
    private var windows: [ArchiveWindow] = []
    private var fromFinderMenu = false, launched = false

    func applicationWillFinishLaunching(_ n: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        buildMenu()
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        launched = true
        DispatchQueue.main.async { if self.windows.isEmpty && !Task.busy && !self.fromFinderMenu { self.welcome(); self.openPanel() } }
        Updater.shared.start()
    }
    func application(_ a: NSApplication, open urls: [URL]) { urls.filter(\.isFileURL).forEach(open) }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { openPanel() }; return true }

    /// Finder eklentisinden gelen istek. URL yalnızca rastgele bir kimlik taşır; yollar ve komut
    /// adlandırılmış panodadır. Böylece bir web sayfası bu şemayla dosya işlemi başlatamaz.
    @objc private func handleURL(_ e: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = e.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let u = URL(string: s), u.scheme == "zipman",
              let id = UUID(uuidString: u.lastPathComponent) else { return }
        let pb = NSPasteboard(name: .init("com.zipman.request." + id.uuidString))
        defer { pb.releaseGlobally() }
        guard let text = pb.string(forType: .string), var lines = try? JSONDecoder().decode([String].self, from: Data(text.utf8)), lines.count > 1 else { return }
        let cmd = lines.removeFirst(), urls = lines.map { URL(fileURLWithPath: $0) }
        if !launched { fromFinderMenu = true } // yalnızca menü için açıldıysa iş bitince kapanır
        // Modal pencere Apple Event yanıtını bekletmesin diye sonraki turda çalışır.
        DispatchQueue.main.async { self.handle(cmd, urls); self.quitIfIdle() }
    }

    private func handle(_ cmd: String, _ urls: [URL]) {
        switch cmd {
        case "add": if let (n, o) = CompressDialog.ask(urls) { compress(urls, name: n, o) }
        case "7z": compress(urls, name: Compressor.suggestedName(urls), CompressOptions())
        case "zip": var o = CompressOptions(); o.format = .zip; compress(urls, name: Compressor.suggestedName(urls), o)
        case _ where cmd.hasPrefix("hash:"):
            let id = String(cmd.dropFirst(5))
            if id == "all" || id == "compare" { showHashes(urls, compare: id == "compare") }
            else if Hasher7z.all.contains(where: { $0.id == id }) { showHashes(urls, ids: [id]) }
        case "open": urls.forEach(open)
        case "here": extractAll(urls, toFolder: false)
        case "folder": extractAll(urls, toFolder: true)
        case "test": testAll(urls)
        default: break
        }
    }

    func hasWindow(under dir: URL) -> Bool { windows.contains { $0.original.path.contains("/" + dir.lastPathComponent + "/") } }
    func applicationDidBecomeActive(_ n: Notification) { DispatchQueue.main.async { self.windows.first { $0.hasChanges }?.checkChanges() } }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        if Task.busy { _ = alert("An operation is in progress", "Wait for it to finish or cancel it."); return .terminateCancel }
        // İçten açılan arşivler (en son açılanlar) önce sorulur.
        for w in windows.reversed() where w.hasChanges { w.window?.makeKeyAndOrderFront(nil); if !w.canClose() { return .terminateCancel } }
        for w in windows { w.window?.delegate = nil; w.cleanup() }
        return .terminateNow
    }

    func open(_ url: URL) {
        if let w = windows.first(where: { $0.window?.representedURL == url }) { w.window?.makeKeyAndOrderFront(nil); return }
        Task.run("Open", name: url.lastPathComponent, { job, pw in try Archive(url, password: pw, job: job) }, done: { [self] a, _ in
            let w = ArchiveWindow(a); windows.append(w)
            NSApp.activate(ignoringOtherApps: true); w.showWindow(nil)
            if !url.path.contains("/ZipMan-") { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        })
    }
    private var hashWindows: [HashWindow] = []
    func show(_ w: HashWindow) { hashWindows.append(w); NSApp.activate(ignoringOtherApps: true); w.showWindow(nil) }
    func closed(_ w: HashWindow) { DispatchQueue.main.async { self.hashWindows.removeAll { $0 === w }; self.quitIfIdle() } }
    func closed(_ w: ArchiveWindow) { DispatchQueue.main.async { self.windows.removeAll { $0 === w }; self.quitIfIdle() } }
    /// Sağ tuştan başlayan iş bitince uygulama arkada açık kalmaz.
    func quitIfIdle() {
        DispatchQueue.main.async { if self.launched && self.fromFinderMenu && self.windows.isEmpty && self.hashWindows.isEmpty && !Task.busy && !Updater.shared.busy { NSApp.terminate(nil) } }
    }
    @objc func openPanel() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.message = "Choose an archive to open"; p.prompt = "Open"
        NSApp.activate(ignoringOtherApps: true)
        p.begin { if $0 == .OK { p.urls.forEach(self.open) } }
    }
    @objc func makeDefault() {
        let names = ["7z", "zip", "rar", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "zst", "tzst", "cab", "arj", "lzh", "lzma", "cpio", "z"]
        guard alert("Make ZipMan the default?", names.joined(separator: ", ") + " files will open in ZipMan when double-clicked.", buttons: ["Make Default", "Cancel"]) == 0 else { return }
        for t in Set(names.compactMap { UTType(filenameExtension: $0) }) {
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: t) { e in if let e { NSLog("ZipMan default: %@ %@", t.identifier, "\(e)") } }
        }
    }
    /// DMG'den veya karantina altında geçici bir yoldan çalışıyorsa Finder eklentisi kalıcı olmaz.
    static func needsMove(_ path: String) -> Bool { path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") }

    /// İlk açılışta bir kez: Applications'a taşıma uyarısı ya da Finder menüsünü açma önerisi.
    private func welcome() {
        if Self.needsMove(Bundle.main.bundlePath) {
            _ = alert("Move ZipMan to Applications", "Drag ZipMan to the Applications folder and open it from there. The Finder menu does not work reliably from this location.")
            return
        }
        let key = "welcomeShown"
        if UserDefaults.standard.bool(forKey: key) || FIFinderSyncController.isExtensionEnabled { return }
        UserDefaults.standard.set(true, forKey: key)
        if alert("Welcome to ZipMan", "Turn on the ZipMan extension to use it from the Finder right-click menu.\n\nIn macOS 15 it is in General ▸ Login Items & Extensions ▸ File Providers. You can do this later from ZipMan ▸ Finder Extension Settings…",
                 buttons: ["Open Extension Settings", "Later"]) == 0 { extensionSettings() }
    }
    @objc func extensionSettings() {
        if #available(macOS 15, *) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }
        else { FIFinderSyncController.showExtensionManagementInterface() }
    }
    /// Derleme numarası (parantez içindeki) gösterilmez; yalnızca üç bölümlü sürüm.
    @objc func about() { NSApp.activate(ignoringOtherApps: true); NSApp.orderFrontStandardAboutPanel(options: [.version: ""]) }
    @objc func licenses() {
        if let u = Bundle.main.url(forResource: "7zip-License", withExtension: "txt") { NSWorkspace.shared.open(u) }
    }
    /// LICENSE ve NOTICE uzantısız; Finder'ın varsayılanına bırakmadan TextEdit'te açılır.
    @objc func ownLicense() {
        let urls = ["NOTICE", "LICENSE"].compactMap { Bundle.main.url(forResource: $0, withExtension: nil) }
        guard let te = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit"), !urls.isEmpty else { NSSound.beep(); return }
        NSWorkspace.shared.open(urls, withApplicationAt: te, configuration: NSWorkspace.OpenConfiguration())
    }

    private func buildMenu() {
        let bar = NSMenu()
        func menu(_ t: String, _ f: (NSMenu) -> Void) { let i = NSMenuItem(); let m = NSMenu(title: t); f(m); i.submenu = m; bar.addItem(i) }
        func add(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String = "", _ target: AnyObject? = nil) { m.addItem(withTitle: t, action: a, keyEquivalent: k).target = target }
        menu("ZipMan") { m in
            add(m, "About ZipMan", #selector(about), "", self)
            add(m, "ZipMan License", #selector(ownLicense), "", self)
            add(m, "7-Zip License", #selector(licenses), "", self)
            m.addItem(.separator())
            add(m, "Check for Updates…", #selector(Updater.checkNow), "", Updater.shared)
            add(m, "Check for Updates Automatically", #selector(Updater.toggle), "", Updater.shared)
            m.addItem(.separator())
            add(m, "Make Default Archive App…", #selector(makeDefault), "", self)
            add(m, "Finder Extension Settings…", #selector(extensionSettings), "", self)
            m.addItem(.separator())
            add(m, "Hide ZipMan", #selector(NSApplication.hide(_:)), "h"); add(m, "Quit ZipMan", #selector(NSApplication.terminate(_:)), "q")
        }
        menu("File") { m in
            add(m, "Open…", #selector(openPanel), "o", self); add(m, "Open Inside", #selector(ArchiveWindow.openInside), "O")
            add(m, "Extract…", #selector(ArchiveWindow.extractTo), "e"); add(m, "Checksums…", #selector(ArchiveWindow.hashSelected), "k")
            add(m, "Add Files…", #selector(ArchiveWindow.addFiles), "+"); add(m, "Rename…", #selector(ArchiveWindow.renameSelected))
            add(m, "Delete…", #selector(ArchiveWindow.deleteSelected))
            add(m, "Test Archive", #selector(ArchiveWindow.test), "t"); add(m, "Info", #selector(ArchiveWindow.info), "i")
            m.addItem(.separator()); add(m, "Close", #selector(NSWindow.performClose(_:)), "w")
        }
        menu("Edit") { m in
            add(m, "Cut", #selector(NSText.cut(_:)), "x"); add(m, "Copy", #selector(NSText.copy(_:)), "c")
            add(m, "Paste", #selector(NSText.paste(_:)), "v"); add(m, "Select All", #selector(NSText.selectAll(_:)), "a")
        }
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.delegate = AppDelegate.shared
app.run()
