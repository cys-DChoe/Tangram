// 창 배치: 반쪽 / 1/4 / 채우기 / 되돌리기 / 다른 모니터로.
// 모든 앱을 Tangram 이 직접 옮김: 시스템 스프링 곡선(Motion.swift)으로 창을 미끄러뜨리고 정수 픽셀 목표에 정확히 멈춤.
// (macOS 기본 타일링은 화면 폭이 홀수면 도착 뒤 1px 튕기고 끝을 기어가서 쓰지 않음)
import AppKit
import QuartzCore

enum Dir: String { case left, right, up, down }

let debug = ProcessInfo.processInfo.environment["TANGRAM_DEBUG"] != nil
func dlog(_ s: @autoclosure () -> String) { if debug { print(s()) } }

final class Tiler {
    static let shared = Tiler()
    var testApp: String? = nil

    // 연달아 누를 때: 스프링으로 움직이는 도중엔 창 위치가 중간값이라, 0.6초 안의 마지막 목표를 현재 위치로 봄
    private var recent: [(win: AXUIElement, target: CGRect, at: Date)] = []
    // 되돌리기용: 처음 배치하기 전 크기
    fileprivate var saved: [(win: AXUIElement, frame: CGRect, tiled: CGRect)] = []
    /// 끌면서 원래 크기로 돌리는 중인 창 (손 뗄 때 크기 확인용)
    fileprivate var dragWriter: DragWriter?
    fileprivate var lastDragCheck: CFTimeInterval = 0
    fileprivate var dragTrace: Tracer.Session?
    fileprivate var restoreTarget: (win: AXUIElement, wid: CGWindowID, size: CGSize)?
    fileprivate var dragCandidate: (win: AXUIElement, wid: CGWindowID, start: CGRect, original: CGRect)?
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

        // 좌/우 반쪽에서 같은 쪽(막힌 쪽)을 또 누르면 옆 화면으로 넘김. 넘어간 화면에선 이어지는 쪽 반쪽에 놓음
        // (오른쪽 반 → 다음 화면 왼쪽 반). 끝 화면이면 반대쪽 끝 화면으로 돌아감
        if let c = col, row == "F", c != "F", !vertical, want == c {
            let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
            if screens.count > 1, let i = screens.firstIndex(of: Geo.screen(for: cur)) {
                let n = screens.count, j = ((i + (want == "R" ? 1 : -1)) % n + n) % n
                let v = Geo.visible(screens[j]), half = v.width / 2
                let target = CGRect(x: want == "R" ? v.minX : v.minX + half, y: v.minY, width: half, height: v.height).integral
                go(t, from: cur, to: target)
                return
            }
        }
        var nc: Character, nr: Character
        if let c = col, let r = row, c != "F", r == "F", vertical { nc = c; nr = want }            // 왼/오 반쪽 → 1/4
        else if let c = col, let r = row, c == "F", r != "F", !vertical { nc = want; nr = r }      // 위/아래 반쪽 → 1/4
        else if let c = col, let r = row, c != "F", r != "F" {                                     // 1/4 → 옆 칸, 막힌 쪽이면 그쪽 반쪽으로
            if vertical { if want == r { nc = "F"; nr = r } else { nc = c; nr = want } }            // 예: 오른쪽 위 1/4 에서 ↑ → 위쪽 반
            else if want == c { nc = c; nr = "F" }                                                 // 예: 오른쪽 위 1/4 에서 → → 오른쪽 반
            else { nc = want; nr = r }
        } else if vertical { nc = "F"; nr = want } else { nc = want; nr = "F" }                    // 그 외 → 반쪽

        let target = CGRect(x: nc == "R" ? vf.minX + hw : vf.minX, y: nr == "B" ? vf.minY + hh : vf.minY,
                            width: nc == "F" ? vf.width : hw, height: nr == "F" ? vf.height : hh).integral
        go(t, from: cur, to: target)
    }

    func fill() {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let vf = Geo.visible(Geo.screen(for: cur))
        go(t, from: cur, to: vf.integral)
    }

    func center() {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        let vf = Geo.visible(Geo.screen(for: cur))
        let w = min(cur.width, vf.width), h = min(cur.height, vf.height)
        go(t, from: cur, to: CGRect(x: vf.midX - w / 2, y: vf.midY - h / 2, width: w, height: h).integral)
    }

    func restore() {
        guard let t = AX.focused(testApp: testApp), let cur = current(t.win) else { return }
        guard let i = savedIndex(t.win) else { return }   // Tangram 이 옮긴 적 없는 창은 그대로
        let back = saved[i].frame
        saved.remove(at: i)
        go(t, from: cur, to: back, remember: false)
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
        go(t, from: cur, to: CGRect(x: x, y: y, width: w, height: h).integral, remember: false)
    }

    // MARK: 실행

    @discardableResult
    private func go(_ t: AX.Target, from: CGRect, to: CGRect, remember rem: Bool = true) -> Int? {
        if Geo.same(from, to, tol: 2) { return nil }
        if rem { remember(t.win, from: from, to: to) }
        else if let i = savedIndex(t.win) { saved[i].tiled = to }   // 모니터 이동 등: 기억한 원래 크기는 두고 배치 자리만 갱신
        recent.append((t.win, to, Date()))
        let token = newToken(t.win)
        if Tracer.enabled {
            let actual = AX.frame(t.win) ?? from
            let appName = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? "?"
            Tracer.shared.record(wid: WS.windowID(pid: t.pid, frame: actual), label: "\(appName) \(Prefs.liveMove ? "live" : "outline")", to: to)
        }
        animateMove(t, to: to, token: token)
        return token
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

    // 크롬·일렉트론은 AXEnhancedUserInterface 가 켜져 있으면 창 이동이 느려져서 움직이는 동안 끔.
    // 빠르게 연달아 누르면 앞 움직임의 마무리가 뒤 움직임 도중에 다시 켜 버려서, 앱마다 몇 개가 진행 중인지 세고 마지막이 끝날 때만 되돌림
    private var enhanced: [pid_t: (count: Int, wasOn: Bool)] = [:]
    private func enhancedOff(_ t: AX.Target) {
        if var e = enhanced[t.pid] { e.count += 1; enhanced[t.pid] = e; return }
        let on = AX.attr(t.app, "AXEnhancedUserInterface") as? Bool ?? false
        if on { AXUIElementSetAttributeValue(t.app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        enhanced[t.pid] = (1, on)
    }
    private func enhancedRestore(_ t: AX.Target) {
        guard var e = enhanced[t.pid] else { return }
        e.count -= 1
        if e.count > 0 { enhanced[t.pid] = e; return }
        enhanced[t.pid] = nil
        if e.wasOn { AXUIElementSetAttributeValue(t.app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }
    private func live(_ t: AX.Target, from: CGRect, to: CGRect, token: Int) {
        let resize = !(abs(from.width - to.width) < 1 && abs(from.height - to.height) < 1)
        enhancedOff(t)
        let writer = AXWriter(win: t.win, from: from, resize: resize)
        let tr = Tracer.session("배치 \(NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? "?") \(Geo.short(from)) → \(Geo.short(to))")
        writer.trace = tr
        liveMotion.run(step: { [self] p in
            guard isCurrent(t.win, token) else { return }
            let r = SpringMotion.lerpPixel(from, to, p)
            tr?.frame(String(format: "p %.3f ", p) + Geo.short(r), ax: 0)
            writer.submit(r)
        }, done: { [self] in
            // 보내 둔 값이 다 들어간 뒤에 마무리
            writer.finish { [self] in
                tr?.end(isCurrent(t.win, token) ? "" : "(다른 동작에 밀림)")
                enhancedRestore(t)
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
    var trace: Tracer.Session?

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
            let ms = Tracer.ms {
                if resize {
                    // 줄어드는 중엔 크기 먼저, 커지는 중엔 위치 먼저 (화면 끝에서 잘리지 않게)
                    if r.width * r.height < last.width * last.height { AX.setSize(win, r.size); AX.setPos(win, r.origin) }
                    else { AX.setPos(win, r.origin); AX.setSize(win, r.size) }
                } else { AX.setPos(win, r.origin) }
            }
            if let tr = trace { DispatchQueue.main.async { tr.note(String(format: "  앱에 씀 %5.1fms ", ms) + Geo.short(r) + (ms > 8 ? "  ← 느림" : "")) } }
            last = r
        }
    }

    /// 지금까지 보낸 값이 다 처리된 뒤 메인 스레드에서 done
    func finish(_ done: @escaping () -> Void) {
        AXWriter.queue.async { DispatchQueue.main.async(execute: done) }
    }
}

// MARK: 끌어서 옮기면 원래 크기로
// Tangram 으로 배치해 둔 창을 끌기 시작하면, 끄는 동안 macOS 기본(fn+Ctrl 타일)처럼 커서를 중심으로 원래 크기로 부드럽게 돌아감.
// 끄는 동안 macOS 는 마우스가 움직인 만큼 창을 조금씩 옮김(상대 이동). 그래서 위치를 절대값으로 덮어쓰면 둘이 싸워 버벅임(0.3.8).
// → 매 프레임 크기만 바꾸고 위치는 macOS 끌기에 맡김. 크기를 줄여도 왼쪽 위가 그대로라 잡은 자리(제목 막대)가 커서 밑에 남음.
//   잡은 자리가 줄어든 창 밖으로 나갈 때만(오른쪽 끝을 잡았을 때) 그만큼만 옮김.
//   앱에 쓰는 일은 메인 스레드 밖에서 (Finder 는 크기+위치 한 번에 20ms 넘게 걸려서 메인에서 하면 프레임이 밀리고 흔들렸음 — 기록으로 확인)
extension Tiler {
    static let dragMotionShared = SpringMotion()

    func startDragRestore() {
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in
            guard let self, Prefs.restoreOnDrag else { return }
            switch e.type {
            case .leftMouseDown: self.dragBegan()
            case .leftMouseDragged:
                self.dragMoved()
            default:
                self.dragCandidate = nil; self.dragReleased()
            }
        }
    }

    /// 누른 자리가 Tangram 이 배치해 둔 창(맨 앞)인지 확인하고 후보로 잡아 둠. AX 는 거의 안 씀(앱 방해 없음)
    private func dragBegan() {
        dragCandidate = nil
        let m = Geo.mouseAX()
        guard saved.contains(where: { $0.tiled.insetBy(dx: -2, dy: -2).contains(m) }) else { return }
        // 누른 자리의 맨 앞 일반 창
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let top = list.first(where: { d in
                  (d[kCGWindowLayer as String] as? Int) == 0 &&
                  ((d[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }?.contains(m) ?? false)
              }),
              let bd = top[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: bd),
              let n = top[kCGWindowNumber as String] as? Int else { return }
        // 기억해 둔 창 중 그 창(창 번호가 같은 것). 같은 앱 창 두 개가 같은 자리에 있어도 엉뚱한 창을 줄이지 않게
        guard let i = saved.lastIndex(where: { AX.windowNumber($0.win) == CGWindowID(n) }),
              Geo.same(f, saved[i].tiled, tol: 24) else { return }   // 아직 배치한 자리 그대로일 때만
        dragCandidate = (saved[i].win, CGWindowID(n), f, saved[i].frame)
    }

    /// 끄는 중: 크기는 그대로인데 위치가 움직이기 시작하면(= 창 옮기기, 가장자리로 크기 조절이 아님) 바로 원래 크기로 줄이기 시작
    private func dragMoved() {
        guard let c = dragCandidate else { return }
        // 배치한 창 안에서 글자를 고르는 등 끌기 이벤트가 많을 때 창 목록을 매번 읽지 않게 30ms 에 한 번만
        let now = CACurrentMediaTime()
        if now - lastDragCheck < 0.03 { return }
        lastDragCheck = now
        guard let f = WS.frame(c.wid) else { return }
        let moved = abs(f.minX - c.start.minX) > 2 || abs(f.minY - c.start.minY) > 2
        let sameSize = abs(f.width - c.start.width) < 2 && abs(f.height - c.start.height) < 2
        if !sameSize { dragCandidate = nil; return }            // 가장자리를 끌어 크기 조절 중 → 건드리지 않음
        guard moved else { return }
        dragCandidate = nil
        let m = Geo.mouseAX()
        if let i = saved.lastIndex(where: { CFEqual($0.win, c.win) }) { saved.remove(at: i) }
        var pid: pid_t = 0
        AXUIElementGetPid(c.win, &pid)
        let app = AXUIElementCreateApplication(pid)
        let from = f.size, to = c.original.size
        let grabX = m.x - f.minX, grabY = m.y - f.minY           // 창 왼쪽 위에서 커서까지 (제목 막대에서 잡은 자리)
        restoreTarget = (c.win, c.wid, to)
        dlog("drag restore start \(from) → \(to)")
        let tr = Tracer.session(String(format: "끌기 복원 %@ %.0fx%.0f → %.0fx%.0f 잡은 자리 %.0f,%.0f",
                                       NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?", from.width, from.height, to.width, to.height, grabX, grabY))
        dragTrace = tr
        let writer = DragWriter(win: c.win, wid: c.wid, from: from, grabX: grabX, grabY: grabY, trace: tr)
        dragWriter = writer

        if Prefs.animMs <= 0 { writer.submit(to); return }
        let enhanced = AX.attr(app, "AXEnhancedUserInterface") as? Bool ?? false
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        Tiler.dragMotionShared.run(step: { p in
            let k = CGFloat(p)
            writer.submit(CGSize(width: (from.width + (to.width - from.width) * k).rounded(),
                                 height: (from.height + (to.height - from.height) * k).rounded()))
        }, done: { [self] in
            writer.finish { [self] in
                if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
                dragTrace?.note("스프링 끝")
            }
        })
    }

    /// 손을 뗐을 때: 혹시 크기가 덜 맞았으면 그 자리에서 크기만 맞춤.
    /// 단 지금 크기가 우리가 마지막으로 쓴 크기와 다르면 다른 쪽(macOS 끝 타일·채우기, 앱 자체)이 바꾼 것이니 그대로 둠
    private func dragReleased() {
        guard let r = restoreTarget else { return }
        restoreTarget = nil
        let tr = dragTrace, writer = dragWriter; dragTrace = nil; dragWriter = nil
        writer?.released = true
        tr?.note("손 뗌")
        func near(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2 }
        func fix(_ n: Int) {
            guard let f = WS.frame(r.wid) else { tr?.end("(창 못 찾음)"); return }
            if near(f.size, r.size) { tr?.end("최종 " + Geo.short(f)); return }
            if let w = writer, !near(f.size, w.lastWritten) { tr?.end("다른 쪽이 크기를 바꿔서 그대로 둠 " + Geo.short(f)); return }
            dlog("release fix \(n) got \(f.size)")
            tr?.note("크기 다시 맞춤 \(n): " + Geo.short(f))
            if n >= 3 { tr?.end("(크기 못 맞춤)") }
            AX.setSize(r.win, r.size)
            if n < 3 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { fix(n + 1) } }
        }
        // 스프링이 아직 도는 중이면 끝난 뒤 확인
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, Prefs.animMs / 1000 + 0.05)) { fix(0) }
    }
}

/// 끄는 동안 크기를 앱에 보내는 일: 메인 스레드 밖, 가장 최신 값만.
/// 위치는 잡은 자리가 줄어든 창 안에 있으면 안 건드림 (macOS 끌기와 싸우지 않게).
final class DragWriter {
    private static let queue = DispatchQueue(label: "tangram.dragwriter", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: CGSize?
    private var busy = false
    private var last: CGSize
    private var _released = false
    /// 손을 뗐으면 위치는 더 안 씀 (남은 프레임 동안 창이 커서를 따라가지 않게). 크기는 끝까지 씀
    var released: Bool { get { lock.lock(); defer { lock.unlock() }; return _released } set { lock.lock(); _released = newValue; lock.unlock() } }
    /// 마지막으로 앱에 쓴 크기 (손 뗌 보정이 "우리가 쓴 값 그대로인지" 볼 때)
    var lastWritten: CGSize { lock.lock(); defer { lock.unlock() }; return last }
    private let win: AXUIElement, wid: CGWindowID
    private let grabX: CGFloat, grabY: CGFloat
    private let trace: Tracer.Session?
    static let margin: CGFloat = 40       // 커서가 창 오른쪽 끝에서 이만큼은 안쪽에 있게

    init(win: AXUIElement, wid: CGWindowID, from: CGSize, grabX: CGFloat, grabY: CGFloat, trace: Tracer.Session?) {
        self.win = win; self.wid = wid; last = from; self.grabX = grabX; self.grabY = grabY; self.trace = trace
    }

    func submit(_ s: CGSize) {
        lock.lock(); pending = s; let start = !busy; if start { busy = true }; lock.unlock()
        if start { DragWriter.queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let s = pending else { busy = false; lock.unlock(); return }
            pending = nil; lock.unlock()
            lock.lock(); let same = s == last, rel = _released; lock.unlock()
            if same { continue }
            // 잡은 자리가 창 밖으로 나가면 그만큼만 옮김 (커서 위치는 이벤트에서 바로 읽음 — 스레드 상관없음)
            let gx = min(grabX, s.width - DragWriter.margin)
            var moved: CGPoint?
            let ms = Tracer.ms {
                if !rel, gx < grabX - 0.5, let m = CGEvent(source: nil)?.location {
                    let p = CGPoint(x: (m.x - gx).rounded(), y: (m.y - grabY).rounded())
                    AX.setSize(win, s); AX.setPos(win, p); moved = p
                } else { AX.setSize(win, s) }
            }
            lock.lock(); last = s; lock.unlock()
            if let tr = trace {
                let m = CGEvent(source: nil)?.location ?? .zero, f = WS.frame(wid) ?? .zero
                let what = String(format: "크기 %.0fx%.0f%@ 실제 %@ 커서-창 %.0f,%.0f", s.width, s.height,
                                  moved.map { String(format: " 위치 %.0f,%.0f", $0.x, $0.y) } ?? "", Geo.short(f), m.x - f.minX, m.y - f.minY)
                DispatchQueue.main.async { tr.frame(what, ax: ms) }
            }
        }
    }

    func finish(_ done: @escaping () -> Void) { DragWriter.queue.async { DispatchQueue.main.async(execute: done) } }
}
