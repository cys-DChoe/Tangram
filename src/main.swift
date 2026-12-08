// Tangram — 단축키로 창을 반쪽·1/4·채우기·다른 모니터로, 두 창 사이 중간 바로 크기 조절.
// 테스트: Tangram --do left|right|up|down|fill|restore|center|prev|next [--app 앱이름]   /  Tangram --pair
import AppKit
import ServiceManagement

func run(_ a: Action) {
    let t = Tiler.shared
    switch a {
    case .left: t.snap(.left)
    case .right: t.snap(.right)
    case .up: t.snap(.up)
    case .down: t.snap(.down)
    case .fill: t.fill()
    case .restore: t.restore()
    case .center: t.center()
    case .prevDisplay: t.moveDisplay(-1)
    case .nextDisplay: t.moveDisplay(1)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    lazy var settings: SettingsWindow = {
        let s = SettingsWindow()
        s.onShortcutsChanged = { HotKeys.registerAll(run) }
        return s
    }()

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "square.split.2x2", accessibilityDescription: "Tangram")
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        HotKeys.registerAll(run)
        Divider.shared.start()
        watchRivals()
        Updater.shared.start()
        Tracer.shared.watchSystemKeys()
        // 권한을 켜면 아이콘 경고가 사라지게 가끔 확인
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.updateIcon() }
        if !AXIsProcessTrusted() {
            // 처음 실행: 권한 목록에 Tangram 을 올리고 설정 창을 띄움
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            settings.show()
        }
        if Prefs.store.object(forKey: "loginSet") == nil {   // 처음 한 번은 로그인 시 실행 켜 둠
            Prefs.store.set(true, forKey: "loginSet")
            try? SMAppService.mainApp.register()
        }
    }

    // 같은 단축키를 쥐는 창 관리 앱이 켜져 있으면 키가 Tangram 까지 안 옴 → 알려 주고 종료 버튼 제공
    static let rivals: [String: String] = [
        "com.knollsoft.Rectangle": "Rectangle", "com.knollsoft.Hookshot": "Rectangle Pro",
        "com.crowdcafe.windowmagnet": "Magnet", "com.divisiblebyzero.Spectacle": "Spectacle",
    ]
    var runningRivals: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { AppDelegate.rivals[$0.bundleIdentifier ?? ""] != nil }
    }
    func watchRivals() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let ra = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      AppDelegate.rivals[ra.bundleIdentifier ?? ""] != nil else { return }
                // 다른 앱이 꺼지면 단축키를 다시 등록해서 확실히 가져옴
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { HotKeys.registerAll(run); self?.updateIcon() }
            }
        }
        updateIcon()
    }
    func updateIcon() {
        let warn = !runningRivals.isEmpty || !AXIsProcessTrusted()
        item.button?.image = NSImage(systemSymbolName: warn ? "exclamationmark.triangle" : "square.split.2x2", accessibilityDescription: "Tangram")
    }
    @objc func quitRivals() { runningRivals.forEach { $0.terminate() } }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { settings.show(); return false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let head = NSMenuItem(title: AXIsProcessTrusted() ? "Tangram" : "Tangram — 손쉬운 사용 권한 필요", action: nil, keyEquivalent: "")
        menu.addItem(head)
        for r in runningRivals {
            let name = AppDelegate.rivals[r.bundleIdentifier ?? ""] ?? "다른 앱"
            let w = NSMenuItem(title: "⚠️ \(name) 이(가) 켜져 있어서 단축키가 겹침 — 눌러서 종료", action: #selector(quitRivals), keyEquivalent: "")
            w.target = self; menu.addItem(w)
        }
        if !AXIsProcessTrusted() {
            let w = NSMenuItem(title: "⚠️ 손쉬운 사용 권한 켜기…", action: #selector(openSettings), keyEquivalent: ""); w.target = self; menu.addItem(w)
        }
        menu.addItem(.separator())

        // 속도: 직접 옮길 때 스프링 시간 (기본 타일링 메뉴가 없는 앱). 시스템 애니메이션 속도는 macOS 가 정함
        let title = NSMenuItem(title: "직접 옮길 때 속도", action: nil, keyEquivalent: ""); title.isEnabled = false
        menu.addItem(title)
        let row = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 28))
        speedSlider.frame = NSRect(x: 18, y: 4, width: 170, height: 20)
        speedSlider.minValue = 0; speedSlider.maxValue = 400; speedSlider.isContinuous = true
        speedSlider.doubleValue = Prefs.animMs; speedSlider.target = self; speedSlider.action = #selector(speedMoved)
        speedLabel.frame = NSRect(x: 190, y: 6, width: 52, height: 16)
        speedLabel.alignment = .right; speedLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        speedLabel.stringValue = AppDelegate.msText(Prefs.animMs)
        row.addSubview(speedSlider); row.addSubview(speedLabel)
        let rowItem = NSMenuItem(); rowItem.view = row; menu.addItem(rowItem)
        for (name, ms) in [("즉시", 0.0), ("빠르게 0.15초", 150.0), ("기본 타일링과 같게 0.24초", Prefs.defaultMs), ("느리게 0.35초", 350.0)] {
            let it = NSMenuItem(title: name, action: #selector(speedPreset(_:)), keyEquivalent: "")
            it.target = self; it.tag = Int(ms); it.state = Int(Prefs.animMs) == Int(ms) ? .on : .off
            it.indentationLevel = 1
            menu.addItem(it)
        }
        menu.addItem(.separator())

        let nat = NSMenuItem(title: "기본 타일링 먼저 쓰기", action: #selector(toggleNative), keyEquivalent: "")
        nat.target = self; nat.state = Prefs.preferNative ? .on : .off; menu.addItem(nat)
        let blue = NSMenuItem(title: "직접 옮길 때 파란 테두리로", action: #selector(toggleOutline), keyEquivalent: "")
        blue.target = self; blue.state = Prefs.liveMove ? .off : .on; menu.addItem(blue)
        let div = NSMenuItem(title: "중간 바", action: #selector(toggleDivider), keyEquivalent: "")
        div.target = self; div.state = Prefs.divider ? .on : .off; menu.addItem(div)
        menu.addItem(.separator())
        let up = NSMenuItem(title: Updater.shared.menuTitle, action: #selector(updateNow), keyEquivalent: "")
        up.target = self; up.isEnabled = Updater.shared.state != .checking && Updater.shared.state != .installing; menu.addItem(up)
        let au = NSMenuItem(title: "자동 업데이트", action: #selector(toggleAutoUpdate), keyEquivalent: "")
        au.target = self; au.state = Updater.auto ? .on : .off; menu.addItem(au)
        let tr = NSMenuItem(title: "움직임 기록 (문제 확인용)", action: #selector(toggleTrace), keyEquivalent: "")
        tr.target = self; tr.state = Tracer.enabled ? .on : .off; menu.addItem(tr)
        menu.addItem(.separator())
        let s = NSMenuItem(title: "설정… (단축키)", action: #selector(openSettings), keyEquivalent: ","); s.target = self; menu.addItem(s)
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    let speedSlider = NSSlider()
    let speedLabel = NSTextField(labelWithString: "")
    static func msText(_ ms: Double) -> String { ms == 0 ? "즉시" : String(format: "%.2f초", ms / 1000) }
    @objc func speedMoved() {
        Prefs.animMs = (speedSlider.doubleValue / 10).rounded() * 10
        speedLabel.stringValue = AppDelegate.msText(Prefs.animMs)
    }
    @objc func speedPreset(_ i: NSMenuItem) { Prefs.animMs = Double(i.tag) }
    @objc func toggleOutline() { Prefs.liveMove.toggle() }
    @objc func updateNow() {
        if case .available = Updater.shared.state { Updater.shared.install() } else { Updater.shared.check(userInitiated: true) }
    }
    @objc func toggleAutoUpdate() { Updater.auto.toggle() }
    @objc func toggleTrace() {
        Tracer.enabled.toggle()
        if Tracer.enabled { Tracer.append("## 기록 시작 \(Date()) Tangram \(Updater.shared.current)\n") }
        Tracer.shared.watchSystemKeys()
    }
    @objc func toggleNative() { Prefs.preferNative.toggle() }
    @objc func toggleDivider() { Prefs.divider.toggle(); Divider.shared.scan() }
    @objc func openSettings() { settings.show() }
}

// MARK: 시작
setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

let app = NSApplication.shared
if let what = arg("--do") {
    // 테스트 모드: 한 번 실행하고 끝
    app.setActivationPolicy(.prohibited)
    Tiler.shared.testApp = arg("--app")
    let map: [String: Action] = ["left": .left, "right": .right, "up": .up, "down": .down, "fill": .fill,
                                 "restore": .restore, "center": .center, "prev": .prevDisplay, "next": .nextDisplay]
    let t0 = Date()
    for w in what.split(separator: ",") {   // 여러 개: left,down,restore
        guard let a = map[String(w)] else { print("unknown \(w)"); exit(1) }
        run(a)
        RunLoop.current.run(until: Date().addingTimeInterval(Double(arg("--wait") ?? "0.8") ?? 0.8))
        if let t = AX.focused(testApp: arg("--app")), let f = AX.frame(t.win) { print("\(w): \(f)") }
    }
    if let t = AX.focused(testApp: arg("--app")), let f = AX.frame(t.win) { print("frame \(f)  (\(Int(Date().timeIntervalSince(t0) * 1000))ms)") }
    exit(0)
}
if let dx = arg("--drag").flatMap(Double.init) {
    app.setActivationPolicy(.prohibited)
    Divider.shared.start()
    Divider.shared.testDrag(CGFloat(dx))
    exit(0)
}
if args.contains("--pair") {
    if let p = Divider.findPair() { print("pair vertical=\(p.vertical) seam=\(p.seam) gap=\(p.gap) span=\(p.span) a=\(p.first.frame) b=\(p.second.frame)") } else { print("no pair") }
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
