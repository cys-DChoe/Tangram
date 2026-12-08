// 업데이트 창: 새 버전과 패치 내용을 보여 주고 허락을 받음 → 다운로드 진행률 → 설치 중 → 다시 켬. 실패하면 이유를 보여 줌
import AppKit

final class UpdateWindow: NSObject, NSWindowDelegate {
    private unowned let updater: Updater
    private var win: NSWindow?
    private enum Mode { case prompt, progress, installing, error }
    private var mode = Mode.prompt
    private let bar = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")

    init(updater: Updater) { self.updater = updater }

    private var appName: String { Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "Tangram" }

    private func window() -> NSWindow {
        if let w = win { return w }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "\(appName) 업데이트"
        w.isReleasedWhenClosed = false
        w.delegate = self
        win = w
        return w
    }

    /// quiet: 자동 확인으로 띄울 때. 보이게만 하고 포커스는 안 가져감 (다른 앱에서 치던 키가 이 창으로 오지 않게)
    private func show(_ content: NSView, quiet: Bool = false) {
        let w = window()
        let wasVisible = w.isVisible
        w.contentView = content
        w.setContentSize(content.frame.size)
        if !wasVisible { w.center() }
        if quiet { w.orderFrontRegardless(); return }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func label(_ s: String, bold: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = bold ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 12)
        l.isSelectable = false
        return l
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.sizeToFit()
        b.frame.size.width = max(b.frame.width, 90)
        return b
    }

    /// 버튼을 오른쪽부터 차례로 놓음. left 는 왼쪽 끝에 놓을 버튼
    private func layoutButtons(_ v: NSView, right: [NSButton], left: NSButton?) {
        var x = v.frame.width - 20
        for b in right {
            x -= b.frame.width
            b.frame.origin = NSPoint(x: x, y: 14)
            v.addSubview(b)
            x -= 8
        }
        if let left { left.frame.origin = NSPoint(x: 20, y: 14); v.addSubview(left) }
    }

    // MARK: 화면

    /// 새 버전 안내 (패치 내용 + 설치 / 나중에 / GitHub에서 보기). 받는 중이면 진행 화면을 보여 줌.
    /// quiet = 자동 확인: 포커스를 안 가져가고, 안내 창이 이미 떠 있으면 다시 만들지 않음
    func present(quiet: Bool = false) {
        if quiet, mode == .prompt, win?.isVisible == true { return }
        switch updater.state {
        case .downloading, .installing: if let w = win { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil) }; return
        default: break
        }
        guard let r = updater.latest else { return }
        mode = .prompt
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 330))
        let head = label("새 버전 \(r.version) (지금 \(updater.current))", bold: true)
        head.frame = NSRect(x: 20, y: 292, width: 420, height: 20)
        v.addSubview(head)
        let sub = label("바뀐 점")
        sub.textColor = .secondaryLabelColor
        sub.frame = NSRect(x: 20, y: 270, width: 420, height: 16)
        v.addSubview(sub)

        let scroll = NSScrollView(frame: NSRect(x: 20, y: 52, width: 420, height: 214))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        tv.isEditable = false
        tv.isSelectable = true
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.textStorage?.setAttributedString(UpdateWindow.render(r.notes))
        scroll.documentView = tv
        v.addSubview(scroll)

        let install = button("설치", #selector(installTapped))   // Enter 는 안 붙임 — 실수로 Enter 를 쳐서 설치되지 않게
        let later = button("나중에", #selector(laterTapped))
        later.keyEquivalent = "\u{1b}"
        layoutButtons(v, right: [install, later], left: button("GitHub에서 보기", #selector(pageTapped)))
        show(v, quiet: quiet)
    }

    /// 다운로드 진행률. total 을 모르면 막대가 왔다 갔다 함
    func showProgress(done: Int64, total: Int64) {
        if mode != .progress || win?.contentView?.subviews.contains(bar) != true {
            mode = .progress
            let v = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 130))
            let head = label("\(appName) \(updater.latest?.version ?? "") 받는 중", bold: true)
            head.frame = NSRect(x: 20, y: 94, width: 420, height: 20)
            v.addSubview(head)
            bar.style = .bar
            bar.minValue = 0; bar.maxValue = 1
            bar.frame = NSRect(x: 20, y: 68, width: 420, height: 20)
            v.addSubview(bar)
            status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            status.textColor = .secondaryLabelColor
            status.frame = NSRect(x: 20, y: 48, width: 420, height: 16)
            v.addSubview(status)
            let cancel = button("취소", #selector(cancelTapped))
            cancel.keyEquivalent = "\u{1b}"
            layoutButtons(v, right: [cancel], left: nil)
            show(v)
        }
        if total > 0 {
            bar.stopAnimation(nil)
            bar.isIndeterminate = false
            bar.doubleValue = min(1, Double(done) / Double(total))
            status.stringValue = "다운로드 중… \(UpdateWindow.mb(done)) / \(UpdateWindow.mb(total))"
        } else {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
            status.stringValue = "다운로드 중… \(UpdateWindow.mb(done))"
        }
    }

    /// dmg 열기·서명 확인·바꿔 끼우기 하는 동안
    func showInstalling() {
        mode = .installing
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 110))
        let head = label("설치 중…", bold: true)
        head.frame = NSRect(x: 20, y: 70, width: 420, height: 20)
        v.addSubview(head)
        let sub = label("끝나면 새 버전으로 다시 켜짐")
        sub.textColor = .secondaryLabelColor
        sub.frame = NSRect(x: 20, y: 50, width: 420, height: 16)
        v.addSubview(sub)
        let spin = NSProgressIndicator(frame: NSRect(x: 20, y: 22, width: 420, height: 20))
        spin.style = .bar
        spin.isIndeterminate = true
        spin.startAnimation(nil)
        v.addSubview(spin)
        show(v)
    }

    /// 실패 이유 + 닫기 / GitHub에서 보기. 앱은 그대로 켜져 있음
    func showError(_ message: String) {
        mode = .error
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 150))
        let head = label("업데이트하지 못함", bold: true)
        head.frame = NSRect(x: 20, y: 112, width: 420, height: 20)
        v.addSubview(head)
        let msg = label(message)
        msg.frame = NSRect(x: 20, y: 52, width: 420, height: 54)
        v.addSubview(msg)
        let close = button("닫기", #selector(closeTapped))
        close.keyEquivalent = "\r"
        layoutButtons(v, right: [close], left: button("GitHub에서 보기", #selector(pageTapped)))
        show(v)
    }

    // MARK: 버튼

    @objc private func installTapped() { updater.install() }
    @objc private func laterTapped() { updater.later(); win?.close() }
    @objc private func pageTapped() { updater.openPage() }
    @objc private func cancelTapped() { updater.cancelDownload() }
    @objc private func closeTapped() { win?.close() }

    func windowWillClose(_ n: Notification) {
        // 안내 창을 그냥 닫으면 "나중에"와 같음. 받는 중에 닫으면 계속 받고 메뉴에서 다시 열 수 있음
        if mode == .prompt { updater.later() }
    }

    // MARK: 도움

    static func mb(_ b: Int64) -> String { String(format: "%.1f MB", Double(b) / 1_000_000) }

    /// 릴리스 노트(마크다운)를 글자 속성으로. 제목은 굵게, 목록은 • 로
    static func render(_ md: String) -> NSAttributedString {
        let text = md.isEmpty ? "(패치 내용 없음)" : md
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") {
                let h = t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                return h.isEmpty ? "" : "**\(h)**"
            }
            for m in ["- ", "* ", "+ "] where t.hasPrefix(m) {
                let indent = String(line.prefix(while: { $0 == " " }))
                return indent + "• " + t.dropFirst(2)
            }
            return String(line)
        }
        let src = lines.joined(separator: "\n")
        let base = NSFont.systemFont(ofSize: 12)
        let out: NSMutableAttributedString
        if let a = try? NSAttributedString(markdown: src, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            out = NSMutableAttributedString(attributedString: a)
        } else {
            out = NSMutableAttributedString(string: src)
        }
        let all = NSRange(location: 0, length: out.length)
        out.addAttribute(.font, value: base, range: all)
        out.addAttribute(.foregroundColor, value: NSColor.labelColor, range: all)
        out.enumerateAttribute(.inlinePresentationIntent, in: all) { value, range, _ in
            guard let raw = value as? UInt else { return }
            let intent = InlinePresentationIntent(rawValue: raw)
            var font = base
            if intent.contains(.code) { font = .monospacedSystemFont(ofSize: 11, weight: .regular) }
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty, let f = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) { font = f }
            out.addAttribute(.font, value: font, range: range)
        }
        return out
    }
}
