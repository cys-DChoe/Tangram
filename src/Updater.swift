// 자동 업데이트: GitHub 최신 릴리스(Tangram.dmg)를 확인해서 새 버전이면 받아서 바꾸고 다시 켬.
// - 받은 앱의 서명이 지금 앱의 서명 요구사항(같은 인증서)을 만족할 때만 설치 → 손쉬운 사용 권한도 그대로 유지
// - 지금 앱이 있는 자리(/Applications 또는 ~/Applications)에 그대로 덮어씀
import AppKit

final class Updater {
    static let shared = Updater()
    static let repo = "cys-DChoe/Tangram"

    enum State: Equatable { case idle, checking, upToDate, available(String), installing, failed(String) }
    private(set) var state: State = .idle { didSet { onChange?() } }
    var onChange: (() -> Void)?
    private var timer: Timer?
    private var latest: (version: String, url: URL)?

    var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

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

    func check(userInitiated: Bool) {
        guard state != .checking, state != .installing else { return }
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
                      let s = dmg["browser_download_url"] as? String, let url = URL(string: s) else {
                    self.state = .failed("업데이트 확인 실패"); return
                }
                let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                guard Updater.newer(v, than: self.current) else { self.state = .upToDate; return }
                self.latest = (v, url)
                self.state = .available(v)
                if Updater.auto || userInitiated { self.install() }
            }
        }.resume()
    }

    func install() {
        guard let l = latest else { return }
        state = .installing
        URLSession.shared.downloadTask(with: l.url) { [weak self] file, _, err in
            guard let self else { return }
            let result: String?
            if let file, err == nil { result = self.replace(withDMG: file) } else { result = "다운로드 실패" }
            DispatchQueue.main.async {
                guard let e = result else { return }   // 성공이면 새 버전으로 바뀌는 중
                Updater.log("failed: \(e)")
                self.state = .failed(e)
                let a = NSAlert(); a.messageText = "Tangram 업데이트 실패"; a.informativeText = e
                a.addButton(withTitle: "확인"); a.addButton(withTitle: "릴리스 페이지 열기")
                NSApp.activate(ignoringOtherApps: true)
                if a.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repo)/releases/latest")!)
                }
            }
        }.resume()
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
        guard sh(["/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, local.path]).0 == 0 else {
            return "dmg 열기 실패"
        }
        let newApp = mount.appendingPathComponent("Tangram.app")
        let staged = work.appendingPathComponent("Tangram.app")
        let copied = sh(["/usr/bin/ditto", newApp.path, staged.path]).0 == 0
        sh(["/usr/bin/hdiutil", "detach", "-quiet", "-force", mount.path])   // 꺼낸 뒤 바로 닫음 (임시 폴더가 깨끗이 지워지게)
        guard copied else { return "복사 실패" }

        // 서명 확인: 지금 앱의 서명 요구사항(같은 인증서·같은 id)을 만족해야 함
        let me = Bundle.main.bundleURL
        let (rc, dr) = sh(["/usr/bin/codesign", "-d", "-r-", me.path])
        guard rc == 0, let line = dr.split(separator: "\n").first(where: { $0.contains("designated =>") }) else { return "현재 서명 읽기 실패" }
        let req = line.components(separatedBy: "designated =>").last!.trimmingCharacters(in: .whitespaces)
        guard sh(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=\(req)", staged.path]).0 == 0 else {
            return "새 버전 서명이 달라서 설치 안 함"
        }
        sh(["/usr/bin/xattr", "-dr", "com.apple.quarantine", staged.path])

        // 바꿔 끼우기는 앱이 켜져 있는 동안 여기서 함. 실패하면 꺼지지 않고 이유를 보여 줌
        // (예전엔 꺼진 뒤 작은 스크립트가 바꾸고 다시 켰는데, 그게 막히면 '꺼지고 안 켜짐'이 됐음)
        let old = work.appendingPathComponent("old-Tangram.app")
        do { try fm.moveItem(at: me, to: old) } catch {
            Updater.log("move current failed: \(error)")
            return "macOS 가 앱 교체를 막음 — 시스템 설정 → 개인정보 보호 및 보안 → 앱 관리에서 Tangram 을 켜 주세요"
        }
        do { try fm.moveItem(at: staged, to: me) } catch {
            Updater.log("move new failed: \(error)")
            try? fm.moveItem(at: old, to: me)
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
        _ = sem.wait(timeout: .now() + 10)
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
        case .idle, .upToDate: return "업데이트 확인 (현재 \(current))"
        case .checking: return "업데이트 확인 중…"
        case .available(let v): return "업데이트 설치: \(v) (현재 \(current))"
        case .installing: return "업데이트 설치 중…"
        case .failed(let e): return "업데이트 확인 — \(e)"
        }
    }
}
