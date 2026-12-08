// 창 배치: 반쪽 / 1/4 / 채우기 / 되돌리기 / 다른 모니터로.
// 1) macOS 기본 타일링 메뉴(윈도우 → 이동 및 크기 조절)를 눌러 시스템 애니메이션으로 옮김 — 부드러움
// 2) 메뉴가 없거나(IntelliJ 같은 자바 앱 등) 눌러도 안 움직이면, 직접 옮김 + 테두리 애니메이션
import AppKit
import QuartzCore

enum Dir: String { case left, right, up, down }

let debug = ProcessInfo.processInfo.environment["TANGRAM_DEBUG"] != nil
func dlog(_ s: @autoclosure () -> String) { if debug { print(s()) } }

final class Tiler {
    static let shared = Tiler()
    var testApp: String? = nil

    // 메뉴 이름 (한국어 / 영어)
    static let moveResize = ["이동 및 크기 조절", "Move & Resize"]
    static let fillNames = ["채우기", "Fill"]
    static let centerNames = ["중앙 정렬", "Center"]
    static let restoreNames = ["이전 크기로 돌아가기", "Return to Previous Size"]
    static let cellNames: [String: [String]] = [
        "LF": ["왼쪽", "Left"], "RF": ["오른쪽", "Right"], "FT": ["상단", "Top"], "FB": ["하단", "Bottom"],
        "LT": ["왼쪽 상단", "Top Left"], "RT": ["오른쪽 상단", "Top Right"],
        "LB": ["왼쪽 하단", "Bottom Left"], "RB": ["오른쪽 하단", "Bottom Right"],
    ].mapValues { $0.map { $0.precomposedStringWithCanonicalMapping } }

    // 연달아 누를 때: 시스템 애니메이션 도중엔 창 위치가 중간값이라, 0.6초 안의 마지막 목표를 현재 위치로 봄
    private var recent: [(win: AXUIElement, target: CGRect, at: Date)] = []
    // 되돌리기용: 처음 배치하기 전 크기
    private var saved: [(win: AXUIElement, frame: CGRect, tiled: CGRect)] = []
    private let outline = Outline()
    // 창마다 마지막 동작 번호. 늦게 도착한 확인·보정·재시도가 더 새 동작을 덮어쓰지 않게 함
    private var seq = 0
    private var latest: [(win: AXUIElement, seq: Int)] = []
    private func newToken(_ w: AXUIElement) -> Int {
        seq += 1
        latest.removeAll { CFEqual($0.win, w) }
        latest.append((w, seq))
        if latest.count > 60 { latest.removeFirst() }
        return seq
    }
    private func isCurrent(_ w: AXUIElement, _ token: Int) -> Bool { latest.last { CFEqual($0.win, w) }?.seq == token }

    private func recentTarget(_ w: AXUIElement) -> CGRect? {
        recent.removeAll { Date().timeIntervalSince($0.at) > 0.6 }
        return recent.last { CFEqual($0.win, w) }?.target
    }
    private func current(_ w: AXUIElement) -> CGRect? { recentTarget(w) ?? AX.frame(w) }
    private func savedIndex(_ w: AXUIElement) -> Int? { saved.lastIndex { CFEqual($0.win, w) } }
    /// 배치 전 크기 기억. 이미 우리가 배치해 둔 자리에서 또 옮기는 거면 처음 크기를 그대로 둠
    private func remember(_ w: AXUIElement, from: CGRect, to: CGRect) {
        if let i = savedIndex(w) {
            if Geo.same(saved[i].tiled, from, tol: 24) { saved[i].tiled = to; return }
            saved.remove(at: i)
        }
        saved.append((w, from, to))
        if saved.count > 60 { saved.removeFirst() }
    }

    // MARK: 동작

    func snap(_ dir: Dir) {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let vf = Geo.visible(Geo.screen(for: cur))
        let T: CGFloat = 24
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= T }
        let hw = vf.width / 2, hh = vf.height / 2
        let L = near(cur.minX, vf.minX), R = near(cur.maxX, vf.maxX), Tp = near(cur.minY, vf.minY), B = near(cur.maxY, vf.maxY)
        var col: Character? = nil, row: Character? = nil
        if near(cur.width, hw) && L { col = "L" } else if near(cur.width, hw) && R { col = "R" } else if near(cur.width, vf.width) && L { col = "F" }
        if near(cur.height, hh) && Tp { row = "T" } else if near(cur.height, hh) && B { row = "B" } else if near(cur.height, vf.height) && Tp { row = "F" }

        let vertical = dir == .up || dir == .down
        let want: Character = [Dir.left: "L", .right: "R", .up: "T", .down: "B"][dir]!
        var nc: Character, nr: Character
        if let c = col, let r = row, c != "F", r == "F", vertical { nc = c; nr = want }            // 왼/오 반쪽 → 1/4
        else if let c = col, let r = row, c == "F", r != "F", !vertical { nc = want; nr = r }      // 위/아래 반쪽 → 1/4
        else if let c = col, let r = row, c != "F", r != "F" {                                     // 1/4 → 옆 칸, 같은 쪽이면 반쪽으로
            if vertical { nc = c; nr = (want == r) ? "F" : want } else { nr = r; nc = (want == c) ? "F" : want }
        } else if vertical { nc = "F"; nr = want } else { nc = want; nr = "F" }                    // 그 외 → 반쪽

        let target = CGRect(x: nc == "R" ? vf.minX + hw : vf.minX, y: nr == "B" ? vf.minY + hh : vf.minY,
                            width: nc == "F" ? vf.width : hw, height: nr == "F" ? vf.height : hh).integral
        let key = String([nc, nr])
        let native: (top: [String], sub: [String]?)? = key == "FF"
            ? (Tiler.fillNames, nil)
            : Tiler.cellNames[key].map { (Tiler.moveResize, $0) }
        go(t, from: cur, to: target, native: native)
    }

    func fill() {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let vf = Geo.visible(Geo.screen(for: cur))
        go(t, from: cur, to: vf.integral, native: (Tiler.fillNames, nil))
    }

    func center() {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let vf = Geo.visible(Geo.screen(for: cur))
        let w = min(cur.width, vf.width), h = min(cur.height, vf.height)
        go(t, from: cur, to: CGRect(x: vf.midX - w / 2, y: vf.midY - h / 2, width: w, height: h).integral,
           native: (Tiler.centerNames, nil))
    }

    func restore() {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        guard let i = savedIndex(t.win) else {
            // 우리가 기억한 크기가 없으면 시스템 메뉴만 시도
            if let item = AX.menuItem(app: t.app, top: Tiler.moveResize, sub: Tiler.restoreNames), AX.enabled(item) {
                AXUIElementPerformAction(item, kAXPressAction as CFString)
            }
            return
        }
        let back = saved[i].frame
        saved.remove(at: i)
        guard let token = go(t, from: cur, to: back, native: (Tiler.moveResize, Tiler.restoreNames), remember: false) else { return }
        // 시스템 "이전 크기"는 macOS 가 기억한 크기라 Tangram 이 기억한 크기와 다를 수 있음 → 끝난 뒤 다르면 맞춰 줌
        // (그 사이 다른 동작을 했으면 건드리지 않음)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [self] in
            guard isCurrent(t.win, token) else { return }
            if let f = AX.frame(t.win), !Geo.same(f, back, tol: 4) { dlog("restore correct \(f) -> \(back)"); animateMove(t, to: back, token: token) }
        }
    }

    /// 옆 모니터로 (delta -1 왼쪽, +1 오른쪽). 화면 안에서의 상대 위치·비율을 유지
    func moveDisplay(_ delta: Int) {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        let now = Geo.screen(for: cur)
        guard let i = screens.firstIndex(of: now), screens.indices.contains(i + delta) else { return }
        let a = Geo.visible(now), b = Geo.visible(screens[i + delta])
        let w = min(b.width, cur.width * b.width / a.width), h = min(b.height, cur.height * b.height / a.height)
        var x = b.minX + (cur.minX - a.minX) * b.width / a.width
        var y = b.minY + (cur.minY - a.minY) * b.height / a.height
        x = min(max(x, b.minX), b.maxX - w); y = min(max(y, b.minY), b.maxY - h)
        go(t, from: cur, to: CGRect(x: x, y: y, width: w, height: h).integral, native: nil, remember: false)
    }

    // MARK: 실행

    @discardableResult
    private func go(_ t: AX.Target, from: CGRect, to: CGRect, native: (top: [String], sub: [String]?)?, remember rem: Bool = true) -> Int? {
        if Geo.same(from, to, tol: 2) { return nil }
        if rem { remember(t.win, from: from, to: to) }
        recent.append((t.win, to, Date()))
        let token = newToken(t.win)

        if Prefs.preferNative, let n = native,
           let item = AX.menuItem(app: t.app, top: n.top, sub: n.sub), AX.enabled(item),
           AXUIElementPerformAction(item, kAXPressAction as CFString) == .success {
            // 메뉴는 눌렸는데 앱이 무시하는 경우가 있어서, 창이 움직이기 시작했는지 확인
            let start = AX.frame(t.win) ?? from
            dlog("native pressed: \(n.sub ?? n.top) from \(from) to \(to)")
            verify(t, start: start, to: to, tries: 0, token: token)
            return token
        }
        animateMove(t, to: to, token: token)
        return token
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    /// 시스템이 실제로 목표 쪽으로 옮기기 시작했는지 확인. 아니면 0.3초 뒤 직접 옮김
    private func verify(_ t: AX.Target, start: CGRect, to: CGRect, tries: Int, token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            guard isCurrent(t.win, token), let f = AX.frame(t.win) else { return }
            // 목표에 가까워졌으면 진행 중, 이미 목표 근처(타일 여백 포함)면 그대로 둠
            if Tiler.distance(f, to) < Tiler.distance(start, to) - 2 || Geo.same(f, to, tol: 24) { return }
            dlog("native not moving (try \(tries)) frame \(f)")
            if tries < 5 { verify(t, start: start, to: to, tries: tries + 1, token: token) } else { animateMove(t, to: to, token: token) }
        }
    }

    private func animateMove(_ t: AX.Target, to: CGRect, token: Int) {
        dlog("direct move to \(to)")
        let ms = Prefs.animMs
        guard ms > 0, let from = AX.frame(t.win) else { place(t, to, token: token); return }
        if Prefs.liveMove { live(t, from: from, to: to, seconds: ms / 1000, token: token); return }
        outline.slide(from: from, to: to, seconds: ms / 1000) { [self] in
            if isCurrent(t.win, token) { place(t, to, token: token) }
        }
    }

    // 실시간 이동: 화면 주사율에 맞춰 창 위치·크기를 조금씩 바꿈. 부드러움은 그 앱이 얼마나 빨리 다시 그리는지에 달림
    private var liveTimer: Timer?
    private var liveDone: (() -> Void)?
    private func live(_ t: AX.Target, from: CGRect, to: CGRect, seconds: Double, token: Int) {
        liveTimer?.invalidate(); liveDone?()          // 이전 이동이 안 끝났으면 바로 마무리
        let start = CACurrentMediaTime()
        let resize = !(abs(from.width - to.width) < 1 && abs(from.height - to.height) < 1)
        let enhanced = AX.attr(t.app, "AXEnhancedUserInterface") as? Bool ?? false
        if enhanced { AXUIElementSetAttributeValue(t.app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        liveDone = { [self] in
            liveDone = nil
            if isCurrent(t.win, token) { AX.setFrame(t.win, to) }
            if enhanced { AXUIElementSetAttributeValue(t.app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
            if isCurrent(t.win, token) { place(t, to, token: token) }
        }
        let fps = Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
        let timer = Timer(timeInterval: 1 / max(60, fps), repeats: true) { [self] tm in
            let x = min(1, (CACurrentMediaTime() - start) / seconds)
            let e = x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2      // ease-in-out (cubic)
            func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * CGFloat(e)).rounded() }
            let r = CGRect(x: lerp(from.minX, to.minX), y: lerp(from.minY, to.minY),
                           width: lerp(from.width, to.width), height: lerp(from.height, to.height))
            if resize {
                // 줄어드는 중엔 크기 먼저, 커지는 중엔 위치 먼저 (화면 끝에서 잘리지 않게)
                if r.width * r.height < from.width * from.height { AX.setSize(t.win, r.size); AX.setPos(t.win, r.origin) }
                else { AX.setPos(t.win, r.origin); AX.setSize(t.win, r.size) }
            } else { AX.setPos(t.win, r.origin) }
            if x >= 1 { tm.invalidate(); liveTimer = nil; liveDone?() }
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    /// 실제로 옮기고, 앱이 늦게 반응해서(자바 앱 첫 호출 등) 안 맞으면 잠깐 뒤 한 번 더
    private func place(_ t: AX.Target, _ to: CGRect, token: Int) {
        AX.withEnhancedOff(t.app) { AX.setFrame(t.win, to) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [self] in
            if isCurrent(t.win, token), let f = AX.frame(t.win), !Geo.same(f, to, tol: 2) {
                dlog("retry place, got \(f)")
                AX.withEnhancedOff(t.app) { AX.setFrame(t.win, to) }
            }
        }
    }
}

/// 직접 옮길 때 쓰는 테두리: 반투명 테두리가 원래 자리 → 목표로 미끄러진 뒤 실제 창을 옮기고 흐려지며 사라짐
final class Outline {
    private let panel: NSPanel
    private var pending: (() -> Void)?
    private var generation = 0

    init() {
        panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let box = NSView(frame: panel.contentView!.bounds)
        box.autoresizingMask = [.width, .height]; box.wantsLayer = true
        box.layer?.cornerRadius = 12; box.layer?.borderWidth = 3
        box.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        box.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        panel.contentView!.addSubview(box)
    }

    func slide(from: CGRect, to: CGRect, seconds: Double, then done: @escaping () -> Void) {
        pending?(); pending = done            // 앞 동작이 안 끝났으면 바로 마무리
        generation += 1; let gen = generation
        panel.setFrame(Geo.toCocoa(from), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = seconds
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(Geo.toCocoa(to), display: true)
        }, completionHandler: { [self] in
            guard gen == generation else { return }
            let d = pending; pending = nil; d?()
            NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.08; panel.animator().alphaValue = 0 },
                                                 completionHandler: { [self] in if gen == generation { panel.orderOut(nil) } })
        })
    }
}
