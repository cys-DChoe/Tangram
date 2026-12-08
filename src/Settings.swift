// 설정 창: 단축키 바꾸기 + 동작 옵션
import AppKit
import ServiceManagement
import Carbon.HIToolbox

/// 누르면 "키를 누르세요"로 바뀌고, 다음에 누른 키 조합을 단축키로 저장하는 버튼
final class RecorderButton: NSButton {
    let action_: Action
    var onChange: (() -> Void)?
    private var monitor: Any?
    private var recording = false

    init(_ a: Action) {
        action_ = a
        super.init(frame: .zero)
        bezelStyle = .rounded; setButtonType(.momentaryPushIn)
        font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        target = self; action = #selector(clicked)
        widthAnchor.constraint(equalToConstant: 130).isActive = true
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() { title = recording ? "키를 누르세요…" : (Prefs.shortcut(action_)?.display ?? "없음") }

    @objc private func clicked() { recording ? stop() : startRecording() }

    /// 지금 녹화 중인 버튼 (한 번에 하나만)
    static weak var current: RecorderButton?

    private func startRecording() {
        RecorderButton.current?.stop()
        RecorderButton.current = self
        recording = true; refresh()
        HotKeys.suspended = true     // 기존 단축키를 눌러도 잡히도록 잠깐 해제
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            let mods = Shortcut.fromCocoa(e.modifierFlags)
            let k = Int(e.keyCode)
            if mods == 0 && k == 53 { self.stop(); return nil }                         // Esc: 취소
            if mods == 0 && (k == 51 || k == 117) { self.save(nil); return nil }        // ⌫: 지우기
            // ⌘/⌃/⌥ 없이 일반 키(Shift 만 포함)는 타자를 가로채니 안 받음. F 키는 예외
            if mods & (cmdKey | controlKey | optionKey) == 0 && !Shortcut.isFunctionKey(k) { NSSound.beep(); return nil }
            self.save(Shortcut(key: k, mods: mods)); return nil
        }
    }
    private func save(_ s: Shortcut?) {
        if let s {   // 다른 동작에 같은 키가 있으면 그쪽을 비움
            for a in Action.allCases where a != action_ && Prefs.shortcut(a) == s { Prefs.setShortcut(a, nil) }
        }
        Prefs.setShortcut(action_, s)
        stop()
    }
    func stop() {
        guard recording else { return }
        if RecorderButton.current === self { RecorderButton.current = nil }
        HotKeys.suspended = false
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        onChange?()
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private var recorders: [RecorderButton] = []
    private let failedLabel = NSTextField(labelWithString: "")
    private let permLabel = NSTextField(labelWithString: "")
    private let permButton = NSButton(title: "권한 설정 열기", target: nil, action: nil)
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 400, target: nil, action: nil)
    private let msLabel = NSTextField(labelWithString: "")
    private let bounceSlider = NSSlider(value: 0, minValue: -0.3, maxValue: 0.3, target: nil, action: nil)
    private let bounceLabel = NSTextField(labelWithString: "")
    private let nativeBox = NSButton(checkboxWithTitle: "macOS 기본 타일링 먼저 쓰기 (시스템 애니메이션, 가장 부드러움)", target: nil, action: nil)
    private let liveBox = NSButton(checkboxWithTitle: "직접 옮길 때 테두리 대신 창 자체를 실시간으로 미끄러뜨리기 (앱에 따라 끊길 수 있음)", target: nil, action: nil)
    private let dividerBox = NSButton(checkboxWithTitle: "나란히 붙은 두 창 사이에 중간 바 (끌어서 두 창 크기 같이 조절)", target: nil, action: nil)
    private let loginBox = NSButton(checkboxWithTitle: "로그인할 때 자동 실행", target: nil, action: nil)
    var onShortcutsChanged: (() -> Void)?

    convenience init() {
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Tangram 설정"
        self.init(window: w)
        w.delegate = self
        build()
    }

    private func header(_ s: String) -> NSTextField {
        let t = NSTextField(labelWithString: s); t.font = .boldSystemFont(ofSize: 13); return t
    }
    private func note(_ s: String) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s); t.font = .systemFont(ofSize: 11); t.textColor = .secondaryLabelColor; return t
    }

    private func build() {
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.edgeInsets = .init(top: 20, left: 24, bottom: 20, right: 24)

        // 권한
        permButton.target = self; permButton.action = #selector(openPermission)
        let permRow = NSStackView(views: [permLabel, permButton]); permRow.spacing = 10
        stack.addArrangedSubview(permRow)
        stack.addArrangedSubview(box())

        // 단축키
        stack.addArrangedSubview(header("단축키"))
        stack.addArrangedSubview(note("칸을 누르고 원하는 키 조합을 누르면 바뀜.  ⌫ 지우기 · ⎋ 취소.  다른 앱에 같은 키가 있어도 Tangram 이 먼저 받음."))
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 6; grid.columnSpacing = 16
        for a in Action.allCases {
            let r = RecorderButton(a)
            r.onChange = { [weak self] in self?.shortcutsChanged() }
            recorders.append(r)
            grid.addRow(with: [NSTextField(labelWithString: a.label), r])
        }
        grid.column(at: 0).xPlacement = .leading
        stack.addArrangedSubview(grid)
        let reset = NSButton(title: "기본값으로", target: self, action: #selector(resetKeys))
        failedLabel.textColor = .systemRed; failedLabel.font = .systemFont(ofSize: 11)
        let resetRow = NSStackView(views: [reset, failedLabel]); resetRow.spacing = 10
        stack.addArrangedSubview(resetRow)
        stack.addArrangedSubview(box())

        // 동작
        stack.addArrangedSubview(header("움직임"))
        nativeBox.target = self; nativeBox.action = #selector(toggles)
        stack.addArrangedSubview(nativeBox)
        stack.addArrangedSubview(note("기본 타일링 메뉴가 없는 앱(IntelliJ 같은 자바 앱 등)은 Tangram 이 직접 옮기고, 아래 시간만큼 테두리(또는 창)가 미끄러짐."))
        slider.target = self; slider.action = #selector(sliderMoved); slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 260).isActive = true
        msLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let l1 = NSTextField(labelWithString: "스프링 시간"); l1.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let sRow = NSStackView(views: [l1, slider, msLabel]); sRow.spacing = 8
        stack.addArrangedSubview(sRow)
        bounceSlider.target = self; bounceSlider.action = #selector(bounceMoved); bounceSlider.isContinuous = true
        bounceSlider.widthAnchor.constraint(equalToConstant: 260).isActive = true
        bounceLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let l2 = NSTextField(labelWithString: "튕김"); l2.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let bRow = NSStackView(views: [l2, bounceSlider, bounceLabel]); bRow.spacing = 8
        stack.addArrangedSubview(bRow)
        let defaults = NSButton(title: "기본 타일링과 같게 (0.24초 · 튕김 0)", target: self, action: #selector(motionDefaults))
        stack.addArrangedSubview(defaults)
        stack.addArrangedSubview(note("macOS 기본 타일링 애니메이션을 재 보니 감쇠 스프링이었음. 같은 시스템 스프링(Spring(duration:bounce:))으로 그림."))
        liveBox.target = self; liveBox.action = #selector(toggles)
        stack.addArrangedSubview(liveBox)
        dividerBox.target = self; dividerBox.action = #selector(toggles)
        stack.addArrangedSubview(dividerBox)
        stack.addArrangedSubview(note("경계에 마우스를 잠깐 올리면 바가 나타남. 지나가기만 하면 안 뜸."))
        stack.addArrangedSubview(box())
        loginBox.target = self; loginBox.action = #selector(toggleLogin)
        stack.addArrangedSubview(loginBox)

        window!.contentView = stack
        refresh()
    }
    private func box() -> NSBox { let b = NSBox(); b.boxType = .separator; b.widthAnchor.constraint(equalToConstant: 472).isActive = true; return b }

    func refresh() {
        let ok = AXIsProcessTrusted()
        permLabel.stringValue = ok ? "✅ 손쉬운 사용 권한 있음" : "⚠️ 손쉬운 사용 권한이 필요함 (창을 옮기려면)"
        permButton.isHidden = ok
        recorders.forEach { $0.refresh() }
        let rivals = NSWorkspace.shared.runningApplications.compactMap { AppDelegate.rivals[$0.bundleIdentifier ?? ""] }
        var warn: [String] = []
        if !HotKeys.failed.isEmpty { warn.append("다른 앱이 이미 쓰는 키: " + HotKeys.failed.map(\.label).joined(separator: ", ")) }
        if !rivals.isEmpty { warn.append("\(rivals.joined(separator: ", ")) 이(가) 켜져 있어서 단축키가 겹칠 수 있음 — 종료하는 걸 권장") }
        failedLabel.stringValue = warn.joined(separator: "\n")
        slider.doubleValue = Prefs.animMs; msLabel.stringValue = Prefs.animMs == 0 ? "즉시" : "\(Int(Prefs.animMs))ms"
        bounceSlider.doubleValue = Prefs.bounce; bounceLabel.stringValue = String(format: "%.2f", Prefs.bounce)
        nativeBox.state = Prefs.preferNative ? .on : .off
        dividerBox.state = Prefs.divider ? .on : .off
        liveBox.state = Prefs.liveMove ? .on : .off
        loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func show() {
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    private func shortcutsChanged() { onShortcutsChanged?(); refresh() }
    @objc private func resetKeys() { RecorderButton.current?.stop(); Prefs.resetShortcuts(); shortcutsChanged() }
    @objc private func bounceMoved() {
        Prefs.bounce = (bounceSlider.doubleValue * 20).rounded() / 20
        bounceLabel.stringValue = String(format: "%.2f", Prefs.bounce)
    }
    @objc private func motionDefaults() { Prefs.animMs = Prefs.defaultMs; Prefs.bounce = 0; refresh() }
    @objc private func sliderMoved() {
        Prefs.animMs = (slider.doubleValue / 10).rounded() * 10
        msLabel.stringValue = Prefs.animMs == 0 ? "즉시" : "\(Int(Prefs.animMs))ms"
    }
    @objc private func toggles() {
        Prefs.preferNative = nativeBox.state == .on
        Prefs.divider = dividerBox.state == .on
        Prefs.liveMove = liveBox.state == .on
        Divider.shared.scan()
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
        refresh()
    }
    @objc private func openPermission() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func windowDidBecomeKey(_ n: Notification) { refresh() }
    // 창을 닫거나 다른 데로 가면 녹화 중단 → 단축키 다시 켜짐
    func windowWillClose(_ n: Notification) { RecorderButton.current?.stop() }
    func windowDidResignKey(_ n: Notification) { RecorderButton.current?.stop() }
}
