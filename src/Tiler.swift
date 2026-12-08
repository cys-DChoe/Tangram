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
        else if let c = col, let r = row, c != "F", r != "F" {                                     // 1/4 → 옆 칸, 막힌 쪽이면 그쪽 반쪽(좌/우)으로
            if vertical { nc = c; nr = (want == r) ? "F" : want }
            else if want == c { nc = c; nr = "F" }                                                 // 예: 오른쪽 위 1/4 에서 → → 오른쪽 반
            else { nc = want; nr = r }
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
            if let item = AX.menuItem(app: t.app, top: Tiler.moveResize, sub: Tiler.restoreNames) {
                AXUIElementPerformAction(item, kAXPressAction as CFString)
            }
            return
        }
        let back = saved[i].frame
        saved.remove(at: i)
        // 시스템 "이전 크기로 돌아가기"가 먹으면 그 결과를 그대로 씀(시스템 애니메이션). 안 먹는 앱만 기억한 크기로 직접 옮김
        go(t, from: cur, to: back, native: (Tiler.moveResize, Tiler.restoreNames), remember: false, anyMove: true)
    }

    /// 옆 모니터로 (delta -1 왼쪽, +1 오른쪽). 화면 안에서의 상대 위치·비율을 유지. 끝에서는 반대쪽 끝으로 돌아감
    func moveDisplay(_ delta: Int) {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        let now = Geo.screen(for: cur)
        // 끝 화면에서 바깥쪽으로 누르면 반대쪽 끝 화면으로 (돌아가며 이동)
        guard screens.count > 1, let i = screens.firstIndex(of: now) else { return }
        let j = ((i + delta) % screens.count + screens.count) % screens.count
        let a = Geo.visible(now), b = Geo.visible(screens[j])
        let w = min(b.width, cur.width * b.width / a.width), h = min(b.height, cur.height * b.height / a.height)
        var x = b.minX + (cur.minX - a.minX) * b.width / a.width
        var y = b.minY + (cur.minY - a.minY) * b.height / a.height
        x = min(max(x, b.minX), b.maxX - w); y = min(max(y, b.minY), b.maxY - h)
        go(t, from: cur, to: CGRect(x: x, y: y, width: w, height: h).integral, native: nil, remember: false)
    }

    // MARK: 실행

    @discardableResult
    private func go(_ t: AX.Target, from: CGRect, to: CGRect, native: (top: [String], sub: [String]?)?,
                    remember rem: Bool = true, anyMove: Bool = false) -> Int? {
        if Geo.same(from, to, tol: 2) { return nil }
        if rem { remember(t.win, from: from, to: to) }
        recent.append((t.win, to, Date()))
        let token = newToken(t.win)

        // 창 번호(윈도우 서버): 이후 확인은 앱을 거치지 않고 이걸로 읽음
        let actual = AX.frame(t.win) ?? from
        let wid = WS.windowID(pid: t.pid, frame: actual)
        let appName = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? "?"

        if Prefs.preferNative, let n = native,
           // 메뉴의 '누를 수 있음' 표시는 macOS 가 늦게 갱신해서 믿지 않음. 눌러 보고 실제로 움직이는지로 판단
           let item = AX.menuItem(app: t.app, top: n.top, sub: n.sub),
           AXUIElementPerformAction(item, kAXPressAction as CFString) == .success {
            // 메뉴는 눌렸는데 앱이 무시하는 경우가 있어서, 창이 움직이기 시작했는지 확인
            dlog("native pressed [\(appName)]: \(n.sub ?? n.top) from \(from) to \(to)")
            Tracer.shared.record(wid: wid, label: "\(appName) native \(n.sub?.first ?? n.top.first ?? "")", to: to)
            verify(t, start: actual, to: to, token: token, anyMove: anyMove, item: item, wid: wid)
            return token
        }
        Tracer.shared.record(wid: wid, label: "\(appName) \(Prefs.liveMove ? "live" : "outline")", to: to)
        animateMove(t, to: to, token: token)
        return token
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    /// 시스템이 실제로 목표 쪽으로 옮기기 시작했는지 0.04초마다 확인.
    /// - 앞 애니메이션이 아직 진행 중이면(macOS 는 그 사이 누른 메뉴를 무시함) 멈출 때까지 기다렸다가 메뉴를 한 번 더 누름
    /// - 다시 눌러도 0.3초 안에 안 움직이면 직접 옮김
    /// anyMove: 시스템이 어디로 옮길지 모르는 동작(되돌리기)은 움직이기만 하면 성공
    private func verify(_ t: AX.Target, start: CGRect, to: CGRect, token: Int, anyMove: Bool, item: AXUIElement, wid: CGWindowID?,
                        prev: CGRect? = nil, tick: Int = 0, idle: Int = 0, repressed: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [self] in
            // 윈도우 서버에서 읽음 (앱 방해 없음). 창 번호를 못 찾았을 때만 AX
            guard isCurrent(t.win, token), let f = wid.flatMap(WS.frame) ?? AX.frame(t.win) else { return }
            let last = prev ?? start
            let changing = !Geo.same(last, f, tol: 0.5)
            if Geo.same(f, to, tol: 24) { return }                                          // 도착(타일 여백 포함)
            if changing && (anyMove || Tiler.distance(f, to) < Tiler.distance(last, to)) { return }   // 목표 쪽으로 가는 중
            let idle = changing ? 0 : idle + 1                                             // 멈춰 있는 틱 수
            dlog("native wait tick \(tick) idle \(idle) changing \(changing) frame \(f)")
            if tick > 40 { animateMove(t, to: to, token: token); return }                   // 1.6초 넘으면 포기
            if !repressed && idle >= 3 {                                                    // 0.12초 멈춰 있음 → 다시 누름
                dlog("re-press native item")
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                verify(t, start: f, to: to, token: token, anyMove: anyMove, item: item, wid: wid, prev: f, tick: tick + 1, idle: 0, repressed: true)
            } else if repressed && idle >= 8 {                                              // 다시 눌러도 0.32초 안 움직임 → 직접
                animateMove(t, to: to, token: token)
            } else {
                verify(t, start: start, to: to, token: token, anyMove: anyMove, item: item, wid: wid, prev: f, tick: tick + 1, idle: idle, repressed: repressed)
            }
        }
    }

    private func animateMove(_ t: AX.Target, to: CGRect, token: Int) {
        dlog("direct move to \(to)")
        let ms = Prefs.animMs
        guard ms > 0, let from = AX.frame(t.win) else { place(t, to, token: token); return }
        if Prefs.liveMove { live(t, from: from, to: to, token: token); return }
        outline.slide(from: from, to: to) { [self] in
            if isCurrent(t.win, token) { place(t, to, token: token) }
        }
    }

    // 실시간 이동: 같은 스프링 곡선으로 매 프레임 창 위치·크기를 바꿈. 부드러움은 그 앱이 얼마나 빨리 다시 그리는지에 달림
    private let liveMotion = SpringMotion()
    private func live(_ t: AX.Target, from: CGRect, to: CGRect, token: Int) {
        let resize = !(abs(from.width - to.width) < 1 && abs(from.height - to.height) < 1)
        let enhanced = AX.attr(t.app, "AXEnhancedUserInterface") as? Bool ?? false
        if enhanced { AXUIElementSetAttributeValue(t.app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        let writer = AXWriter(win: t.win, from: from, resize: resize)
        liveMotion.run(step: { [self] p in
            guard isCurrent(t.win, token) else { return }
            writer.submit(SpringMotion.lerpPixel(from, to, p))
        }, done: { [self] in
            // 보내 둔 값이 다 들어간 뒤에 마무리
            writer.finish { [self] in
                if enhanced { AXUIElementSetAttributeValue(t.app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
                if isCurrent(t.win, token) { place(t, to, token: token) }
            }
        })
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

    private let motion = SpringMotion()

    func slide(from: CGRect, to: CGRect, then done: @escaping () -> Void) {
        generation += 1; let gen = generation
        panel.alphaValue = 1
        panel.setFrame(Geo.toCocoa(from), display: true)
        panel.orderFrontRegardless()
        motion.run(step: { [self] p in
            panel.setFrame(Geo.toCocoa(SpringMotion.lerpPixel(from, to, p)), display: true)
        }, done: { [self] in
            done()
            guard gen == generation else { return }
            NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.08; panel.animator().alphaValue = 0 },
                                                 completionHandler: { [self] in if gen == generation { panel.orderOut(nil) } })
        })
    }
}

/// 움직이는 동안 창에 위치·크기를 보내는 일을 메인 스레드 밖에서 함.
/// 앱마다 처리 속도가 달라서(IntelliJ 는 크기 변경 한 번에 약 7ms, 120Hz 한 프레임은 8.3ms) 메인 스레드에서 매 프레임 기다리면
/// 프레임 간격이 3ms·20ms 로 들쭉날쭉해져 부들거림. → 프레임 시계는 그대로 두고, 앱이 받을 수 있을 때 가장 최신 값만 보냄.
final class AXWriter {
    private static let queue = DispatchQueue(label: "tangram.axwriter", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: CGRect?
    private var busy = false
    private var last: CGRect
    private let win: AXUIElement
    private let resize: Bool

    init(win: AXUIElement, from: CGRect, resize: Bool) { self.win = win; self.last = from; self.resize = resize }

    func submit(_ r: CGRect) {
        lock.lock()
        pending = r
        let start = !busy
        if start { busy = true }
        lock.unlock()
        if start { AXWriter.queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let r = pending else { busy = false; lock.unlock(); return }
            pending = nil
            lock.unlock()
            if r == last { continue }
            if resize {
                // 줄어드는 중엔 크기 먼저, 커지는 중엔 위치 먼저 (화면 끝에서 잘리지 않게)
                if r.width * r.height < last.width * last.height { AX.setSize(win, r.size); AX.setPos(win, r.origin) }
                else { AX.setPos(win, r.origin); AX.setSize(win, r.size) }
            } else { AX.setPos(win, r.origin) }
            last = r
        }
    }

    /// 지금까지 보낸 값이 다 처리된 뒤 메인 스레드에서 done
    func finish(_ done: @escaping () -> Void) {
        AXWriter.queue.async { DispatchQueue.main.async(execute: done) }
    }
}
