import AppKit

/// Günde bir kez GitHub'a bakar. İndirme onayla yapılır; kurulum kullanıcıya kalır.
final class Updater: NSObject, NSMenuItemValidation {
    static let shared = Updater()
    private static let autoKey = "automaticUpdateCheck", lastKey = "lastUpdateCheck"
    static let day: TimeInterval = 24 * 60 * 60
    private(set) var busy = false
    private var timer: Timer?
    private var manual = false
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var automatic: Bool { UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true }

    static func due(last: Date?, now: Date) -> Bool {
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= day
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.autoCheck() }
        autoCheck()
    }
    private func autoCheck() {
        guard automatic, !busy, Self.due(last: UserDefaults.standard.object(forKey: Self.lastKey) as? Date, now: Date()) else { return }
        check(manual: false)
    }
    @objc func checkNow() { if busy { manual = true } else { check(manual: true) } }
    @objc func toggle() { UserDefaults.standard.set(!automatic, forKey: Self.autoKey); autoCheck() }
    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        if m.action == #selector(toggle) { m.state = automatic ? .on : .off }
        return true
    }

    private func check(manual: Bool) {
        busy = true; self.manual = manual
        UserDefaults.standard.set(Date(), forKey: Self.lastKey) // başarısız olsa da günde bir istek
        let current = version
        DispatchQueue.global(qos: .utility).async {
            let r = Result { try Update.latest(Update.fetch(Update.feed, limit: 5_000_000, timeout: 15), current: current) }
            DispatchQueue.main.async { self.finish(r) }
        }
    }
    private func finish(_ r: Result<Update?, Error>) {
        // Açık bir işlemin, sayfanın veya uyarının üstüne çıkmaz; o bitince sorar.
        if Task.busy || NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.finish(r) }
            return
        }
        switch r {
        case .success(let u?):
            if manual || automatic, alert("Update Available", "ZipMan \(u.version) is available. You have \(version).", buttons: ["Download…", "Later"]) == 0 { download(u) }
        case .success(nil): if manual { _ = alert("ZipMan Is Up to Date", "You have the latest version, \(version).") }
        case .failure(let e): if manual { _ = alert("Could Not Check for Updates", e.localizedDescription, style: .warning) }
        }
        busy = false
        AppDelegate.shared.quitIfIdle()
    }
    private func download(_ u: Update) {
        let p = NSSavePanel(); p.nameFieldStringValue = u.file; p.canCreateDirectories = true
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let dest = p.url else { return }
        Task.run("Download", name: u.file, { job, _ in
            let d = try Update.fetch(u.url, limit: u.size, timeout: 600, job: job)
            if job.cancelled { throw ZError.cancelled }
            try u.save(d, to: dest)
        }, done: { _, _ in
            NSWorkspace.shared.activateFileViewerSelecting([dest])
            _ = alert("Download Complete", "The SHA-256 of \(u.file) was verified. To install it, quit ZipMan, open the disk image and drag ZipMan to Applications.")
        })
    }
}
