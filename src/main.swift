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

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { settings.show(); return false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let head = NSMenuItem(title: AXIsProcessTrusted() ? "Tangram" : "Tangram — 손쉬운 사용 권한 필요", action: nil, keyEquivalent: "")
        menu.addItem(head)
        menu.addItem(.separator())
        for a in Action.allCases {
            let it = NSMenuItem(title: a.label, action: #selector(runItem(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = a.rawValue
            if let s = Prefs.shortcut(a) {
                it.title = a.label + "    " + s.display
            }
            menu.addItem(it)
        }
        menu.addItem(.separator())
        let nat = NSMenuItem(title: "기본 타일링 먼저 쓰기", action: #selector(toggleNative), keyEquivalent: "")
        nat.target = self; nat.state = Prefs.preferNative ? .on : .off; menu.addItem(nat)
        let div = NSMenuItem(title: "중간 바", action: #selector(toggleDivider), keyEquivalent: "")
        div.target = self; div.state = Prefs.divider ? .on : .off; menu.addItem(div)
        menu.addItem(.separator())
        let s = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ","); s.target = self; menu.addItem(s)
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func runItem(_ i: NSMenuItem) {
        // 메뉴를 닫은 뒤 원래 앱 창에 적용
        if let raw = i.representedObject as? String, let a = Action(rawValue: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { run(a) }
        }
    }
    @objc func toggleNative() { Prefs.preferNative.toggle() }
    @objc func toggleDivider() { Prefs.divider.toggle(); Divider.shared.scan() }
    @objc func openSettings() { settings.show() }
}

// MARK: 시작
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
