// 업데이트: GitHub 최신 릴리스(Tangram.dmg)를 확인해서 새 버전이면 패치 내용을 보여 주고, 허락받으면 받아서 바꾸고 다시 켬.
// - 저절로 받거나 설치하지 않음. "나중에" 누른 버전은 다음에 켤 때나 메뉴에서 직접 확인할 때까지 다시 안 물어봄
// - 받은 앱의 서명이 지금 앱의 서명 요구사항(같은 인증서)을 만족할 때만 설치 → 손쉬운 사용 권한도 그대로 유지
// - 지금 앱이 있는 자리(/Applications 또는 ~/Applications)에 그대로 덮어씀
import AppKit

final class Updater: NSObject, URLSessionDownloadDelegate {
    static let shared = Updater()
    static let repo = "cys-DChoe/Tangram"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!

    struct Release { let version: String; let url: URL; let notes: String; let page: URL; let size: Int64 }

    enum State: Equatable { case idle, checking, upToDate, available(String), downloading(Double), installing, failed(String) }
    private(set) var state: State = .idle { didSet { onChange?() } }
    var onChange: (() -> Void)?
    private var timer: Timer?
    private(set) var latest: Release?
    private var skipped: String?          // "나중에" 누른 버전 (앱을 다시 켜면 잊음)
    private var task: URLSessionDownloadTask?
    private var cancelled = false
    private lazy var session: URLSession = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        return URLSession(configuration: .default, delegate: self, delegateQueue: q)
    }()
    lazy var window = UpdateWindow(updater: self)

    var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// 자동으로 업데이트 확인 (끄면 메뉴에서 직접 확인할 때만)
    static var auto: Bool {
        get { Prefs.store.object(forKey: "autoUpdate") as? Bool ?? true }
        set { Prefs.store.set(newValue, forKey: "autoUpdate") }
    }

    func start() {
        // 켜고 10초 뒤, 그다음 하루에 한 번
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.check(userInitiated: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.check(userInitiated: false) }
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private var busy: Bool {
        switch state { case .checking, .installing, .downloading: return true; default: return false }
    }

    /// 메뉴의 업데이트 항목: 새 버전이 있거나 받는 중이면 창을 보여 주고, 아니면 바로 확인
    func menuAction() {
        switch state {
        case .available, .downloading: skipped = nil; window.present()
        default: check(userInitiated: true)
        }
    }

    func check(userInitiated: Bool) {
        guard !busy else { return }
        if !userInitiated && !Updater.auto { return }
        if userInitiated { skipped = nil }
        state = .checking
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Tangram-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let data, err == nil,
                      let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = j["tag_name"] as? String,
                      let assets = j["assets"] as? [[String: Any]],
                      let dmg = assets.first(where: { ($0["name"] as? String) == "Tangram.dmg" }),
                      let s = dmg["browser_download_url"] as? String, let url = URL(string: s),
                      url.scheme == "https", url.host == "github.com" else {             // GitHub 에서 받는 것만
                    self.state = .failed("업데이트 확인 실패")
                    if userInitiated { self.window.showError("업데이트 확인 실패 — 인터넷 연결을 확인해 주세요") }
                    return
                }
                let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                guard Updater.newer(v, than: self.current) else {
                    self.state = .upToDate
                    if userInitiated { self.showUpToDate() }
                    return
                }
                let page = (j["html_url"] as? String).flatMap(URL.init(string:)) ?? Updater.releasesPage
                let size = (dmg["size"] as? NSNumber)?.int64Value ?? 0
                self.latest = Release(version: v, url: url, notes: j["body"] as? String ?? "", page: page, size: size)
                self.state = .available(v)
                if userInitiated || self.skipped != v { self.window.present(quiet: !userInitiated) }
            }
        }.resume()
    }

    private func showUpToDate() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert(); a.messageText = "최신 버전입니다 (\(current))"
        a.addButton(withTitle: "확인")
        a.runModal()
    }

    /// "나중에": 이 버전은 다음에 켤 때나 직접 확인할 때까지 다시 안 물어봄
    func later() {
        if let v = latest?.version { skipped = v }
    }

    func openPage() {
        NSWorkspace.shared.open(latest?.page ?? Updater.releasesPage)
    }

    func install() {
        guard let l = latest, !busy else { return }
        cancelled = false
        state = .downloading(0)
        window.showProgress(done: 0, total: l.size)
        task = session.downloadTask(with: l.url)
        task?.resume()
    }

    func cancelDownload() {
        guard case .downloading = state else { return }
        cancelled = true
        task?.cancel()
    }

    // MARK: 다운로드 (delegate 는 작업 큐에서 불림)

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten done: Int64, totalBytesExpectedToWrite expected: Int64) {
        DispatchQueue.main.async {
            guard case .downloading = self.state else { return }
            let total = expected > 0 ? expected : (self.latest?.size ?? 0)
            self.state = .downloading(total > 0 ? min(1, Double(done) / Double(total)) : 0)
            self.window.showProgress(done: done, total: total)
        }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        // 이 함수가 끝나면 받은 파일이 지워지니 먼저 옮겨 둠
        if let code = (downloadTask.response as? HTTPURLResponse)?.statusCode, code != 200 {
            fail("다운로드 실패 (HTTP \(code))"); return
        }
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("tangram-dl-\(UUID().uuidString).dmg")
        do { try FileManager.default.moveItem(at: file, to: keep) } catch { fail("다운로드한 파일 옮기기 실패"); return }
        DispatchQueue.main.async {
            // 다 받은 순간 '취소'를 눌렀으면 설치하지 않음
            if self.cancelled {
                self.cancelled = false
                try? FileManager.default.removeItem(at: keep)
                if let v = self.latest?.version { self.state = .available(v); self.window.present() } else { self.state = .idle }
                return
            }
            self.state = .installing
            self.window.showInstalling()
            DispatchQueue.global(qos: .userInitiated).async {
                let result = self.replace(withDMG: keep)
                try? FileManager.default.removeItem(at: keep)
                if let e = result { self.fail(e) }   // 성공이면 새 버전으로 바뀌는 중
            }
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        DispatchQueue.main.async {
            self.task = nil
            if self.cancelled || (error as NSError).code == NSURLErrorCancelled {
                self.cancelled = false
                if let v = self.latest?.version { self.state = .available(v); self.window.present() } else { self.state = .idle }
                return
            }
            self.fail("다운로드 실패 — \(error.localizedDescription)")
        }
    }

    private func fail(_ e: String) {
        DispatchQueue.main.async {
            Updater.log("failed: \(e)")
            self.task = nil
            self.state = .failed(e)
            self.window.showError(e)
        }
    }

    @discardableResult
    private func sh(_ args: [String]) -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: args[0]); p.arguments = Array(args.dropFirst())
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        p.waitUntilExit()
        return (p.terminationStatus, String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }

    /// dmg 를 열어 새 앱을 꺼내고, 서명 확인 후 지금 앱 자리에 바꿔 넣고 다시 켬. 실패하면 이유를 돌려줌
    private func replace(withDMG dmg: URL) -> String? {
        let fm = FileManager.default
        // 격리된 채로 dmg·다운로드 폴더에서 켠 앱은 macOS 가 읽기 전용 임시 위치에서 실행시켜서 바꿔 끼울 수 없음
        if Bundle.main.bundlePath.contains("/AppTranslocation/") {
            return "Tangram 을 Applications 폴더로 옮긴 뒤 다시 켜야 업데이트할 수 있음"
        }
        Updater.log("install \(latest?.version ?? "?") into \(Bundle.main.bundlePath)")
        let work = fm.temporaryDirectory.appendingPathComponent("tangram-update-\(UUID().uuidString)")
        let mount = work.appendingPathComponent("mnt")
        try? fm.createDirectory(at: mount, withIntermediateDirectories: true)
        let local = work.appendingPathComponent("Tangram.dmg")
        try? fm.moveItem(at: dmg, to: local)
        // 바꿔 끼우기 전에 실패하면 작업 폴더(받은 dmg, 꺼낸 앱)를 지움
        func fail(_ why: String) -> String { try? fm.removeItem(at: work); return why }
        guard sh(["/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, local.path]).0 == 0 else {
            return fail("dmg 열기 실패")
        }
        let newApp = mount.appendingPathComponent("Tangram.app")
        let staged = work.appendingPathComponent("Tangram.app")
        let copied = sh(["/usr/bin/ditto", newApp.path, staged.path]).0 == 0
        sh(["/usr/bin/hdiutil", "detach", "-quiet", "-force", mount.path])   // 꺼낸 뒤 바로 닫음 (임시 폴더가 깨끗이 지워지게)
        guard copied else { return fail("복사 실패") }

        // 서명 확인: 지금 앱의 서명 요구사항(같은 인증서·같은 id)을 만족해야 함
        let me = Bundle.main.bundleURL
        let (rc, dr) = sh(["/usr/bin/codesign", "-d", "-r-", me.path])
        guard rc == 0, let line = dr.split(separator: "\n").first(where: { $0.contains("designated =>") }) else { return fail("현재 서명 읽기 실패") }
        let req = line.components(separatedBy: "designated =>").last!.trimmingCharacters(in: .whitespaces)
        guard sh(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=\(req)", staged.path]).0 == 0 else {
            return fail("새 버전 서명이 달라서 설치 안 함")
        }
        sh(["/usr/bin/xattr", "-dr", "com.apple.quarantine", staged.path])

        // 바꿔 끼우기는 앱이 켜져 있는 동안 여기서 함. 실패하면 꺼지지 않고 이유를 보여 줌
        // (예전엔 꺼진 뒤 작은 스크립트가 바꾸고 다시 켰는데, 그게 막히면 '꺼지고 안 켜짐'이 됐음)
        let old = work.appendingPathComponent("old-Tangram.app")
        do { try fm.moveItem(at: me, to: old) } catch {
            Updater.log("move current failed: \(error)")
            try? fm.removeItem(at: work)
            return "macOS 가 앱 교체를 막음 — 시스템 설정 → 개인정보 보호 및 보안 → 앱 관리에서 Tangram 을 켜 주세요"
        }
        do { try fm.moveItem(at: staged, to: me) } catch {
            Updater.log("move new failed: \(error)")
            if (try? fm.moveItem(at: old, to: me)) != nil { try? fm.removeItem(at: work) }   // 되돌리지 못했으면 예전 앱이 작업 폴더에 있으니 남김
            return "새 버전 넣기 실패 — 앱 관리 권한을 확인해 주세요"
        }
        Updater.log("replaced \(me.path) with \(latest?.version ?? "?")")

        // 새 버전을 먼저 띄우고(지금 앱이 끝날 때까지 기다리게 함) 지금 앱은 종료
        let sem = DispatchSemaphore(value: 0)
        var launchError: Error?
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.activates = false
        cfg.arguments = ["--after-update", String(getpid()), work.path]
        NSWorkspace.shared.openApplication(at: me, configuration: cfg) { _, e in launchError = e; sem.signal() }
        if sem.wait(timeout: .now() + 10) == .timedOut {
            Updater.log("relaunch not confirmed in 10s")
            return "새 버전은 설치됨 — 다시 켜졌는지 확인이 안 돼서 지금 앱은 그대로 둠. 이 앱을 끄고 Tangram 을 다시 켜 주세요"
        }
        if let e = launchError {
            Updater.log("relaunch failed: \(e)")
            return "새 버전은 설치됨 — 직접 다시 켜 주세요"
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return nil
    }

    static let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Tangram-update.log")
    static func log(_ s: String) {
        let d = Data("\(Date()) \(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(d); try? h.close() } else { try? d.write(to: logURL) }
    }

    /// 업데이트로 새로 켜졌을 때: 이전 앱이 끝날 때까지 기다리고(단축키 겹침 방지) 남은 임시 파일을 지움
    static func finishIfRelaunched(_ args: [String]) {
        guard let i = args.firstIndex(of: "--after-update"), i + 2 < args.count, let pid = pid_t(args[i + 1]) else { return }
        let deadline = Date().addingTimeInterval(8)
        while kill(pid, 0) == 0 && Date() < deadline { usleep(50_000) }
        let work = args[i + 2]
        if work.contains("tangram-update-") { try? FileManager.default.removeItem(atPath: work) }
        log("relaunched \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?")")
    }

    var menuTitle: String {
        switch state {
        case .idle: return "업데이트 확인 (현재 \(current))"
        case .upToDate: return "최신 버전 (\(current)) — 업데이트 확인"
        case .checking: return "업데이트 확인 중…"
        case .available(let v): return "새 버전 \(v) 있음 — 보기"
        case .downloading(let p): return "업데이트 다운로드 중 \(Int(p * 100))%"
        case .installing: return "업데이트 설치 중…"
        case .failed(let e): return "업데이트 확인 — \(e)"
        }
    }

    /// 메뉴 항목을 누를 수 있는지 (확인·설치 중에는 막음)
    var menuEnabled: Bool { state != .checking && state != .installing }
}
