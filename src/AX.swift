// 접근성(AX) API 도우미 + 좌표 변환.
// AX 좌표: 주 화면 왼쪽 위가 원점, 아래로 갈수록 y 증가.  NSScreen 좌표: 왼쪽 아래 원점.
import AppKit
import ApplicationServices

enum Geo {
    static var H0: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    static func toAX(_ r: NSRect) -> CGRect { CGRect(x: r.minX, y: H0 - r.maxY, width: r.width, height: r.height) }
    static func toCocoa(_ r: CGRect) -> NSRect { NSRect(x: r.minX, y: H0 - r.maxY, width: r.width, height: r.height) }
    static func mouseAX() -> CGPoint { let p = NSEvent.mouseLocation; return CGPoint(x: p.x, y: H0 - p.y) }
    static func area(_ r: CGRect) -> CGFloat { r.isNull || r.isEmpty ? 0 : r.width * r.height }
    /// 창이 속한 화면: 가운데 점이 들어 있는 화면, 없으면 가장 많이 겹치는 화면
    static func screen(for r: CGRect) -> NSScreen {
        let c = CGPoint(x: r.midX, y: r.midY)
        if let s = NSScreen.screens.first(where: { toAX($0.frame).contains(c) }) { return s }
        return NSScreen.screens.max { area(toAX($0.frame).intersection(r)) < area(toAX($1.frame).intersection(r)) } ?? NSScreen.screens[0]
    }
    /// Dock·메뉴 막대를 뺀 영역(AX 좌표)
    static func visible(_ s: NSScreen) -> CGRect { toAX(s.visibleFrame) }
    static func same(_ a: CGRect, _ b: CGRect, tol: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tol && abs(a.minY - b.minY) <= tol && abs(a.width - b.width) <= tol && abs(a.height - b.height) <= tol
    }
}

enum AX {
    static func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    static func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func title(_ e: AXUIElement) -> String { (attr(e, kAXTitleAttribute) as? String ?? "").precomposedStringWithCanonicalMapping }
    static func enabled(_ e: AXUIElement) -> Bool { attr(e, kAXEnabledAttribute) as? Bool ?? true }

    static func frame(_ w: AXUIElement) -> CGRect? {
        guard let pv = attr(w, kAXPositionAttribute), let sv = attr(w, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
    static func setPos(_ w: AXUIElement, _ p: CGPoint) {
        var q = p; AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &q)!)
    }
    static func setSize(_ w: AXUIElement, _ s: CGSize) {
        var q = s; AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &q)!)
    }
    /// 크기→위치→크기 순서로 맞추고, 안 맞으면 한 번 더.
    /// (먼저 옮기면 큰 창이 화면 밖으로 걸려 크기가 잘리고, 먼저 키우면 화면 끝에서 잘림 → 크기를 앞뒤로 두 번)
    static func setFrame(_ w: AXUIElement, _ r: CGRect) {
        setSize(w, r.size); setPos(w, r.origin); setSize(w, r.size)
        if let f = frame(w), !Geo.same(f, r, tol: 2) { setPos(w, r.origin); setSize(w, r.size); setPos(w, r.origin) }
    }

    /// 크롬·일렉트론 앱은 AXEnhancedUserInterface 가 켜져 있으면 창 이동이 느려짐 → 잠깐 끄고 되돌림
    static func withEnhancedOff(_ app: AXUIElement, _ body: () -> Void) {
        let on = attr(app, "AXEnhancedUserInterface") as? Bool ?? false
        if on { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        body()
        if on { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }

    struct Target { let pid: pid_t; let app: AXUIElement; let win: AXUIElement }
    /// 맨 앞 앱의 포커스 창. testApp 을 주면 그 이름의 앱 창(테스트용).
    static func focused(testApp: String? = nil) -> Target? {
        let ra = testApp != nil
            ? NSWorkspace.shared.runningApplications.first {
                ($0.localizedName == testApp || $0.executableURL?.lastPathComponent == testApp)
                    && !(attr(AXUIElementCreateApplication($0.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] ?? []).isEmpty
              }
            : NSWorkspace.shared.frontmostApplication
        guard let pid = ra?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        // 포커스 창이 일반 창이 아니면(Finder 바탕화면 등) 일반 창 중 맨 앞 것
        func standard(_ e: AXUIElement) -> Bool {
            (attr(e, kAXSubroleAttribute) as? String) == (kAXStandardWindowSubrole as String) && !(attr(e, kAXMinimizedAttribute) as? Bool ?? false)
        }
        var win: AXUIElement? = nil
        if let f = attr(app, kAXFocusedWindowAttribute), standard(f as! AXUIElement) { win = (f as! AXUIElement) }
        if win == nil, let m = attr(app, kAXMainWindowAttribute), standard(m as! AXUIElement) { win = (m as! AXUIElement) }
        if win == nil { win = (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first(where: standard) }
        guard let win else { return nil }
        return Target(pid: pid, app: app, win: win)
    }
    /// pid 의 창 중 frame 이 같은 창
    static func window(pid: pid_t, matching r: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        let ws = attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return ws.first { frame($0).map { Geo.same($0, r, tol: 4) } ?? false }
    }

    /// 앱 메뉴 막대에서 항목 찾기. sub 가 있으면 top 이름의 하위 메뉴 안에서 찾음.
    /// 윈도우 메뉴는 보통 끝에서 두 번째라 뒤에서부터 훑음.
    static func menuItem(app: AXUIElement, top: [String], sub: [String]? = nil) -> AXUIElement? {
        guard let barRef = attr(app, kAXMenuBarAttribute) else { return nil }
        let bar = barRef as! AXUIElement
        // 윈도우 메뉴 = "이동 및 크기 조절" 항목이 있는 메뉴. 다른 메뉴의 같은 이름(편집 → 채우기 등)은 건드리지 않음
        let moveResize = ["이동 및 크기 조절", "Move & Resize"].map { $0.precomposedStringWithCanonicalMapping }
        for barItem in children(bar).dropFirst().reversed() {
            guard let menu = children(barItem).first else { continue }
            let items = children(menu)
            let titles = items.map(title)
            guard titles.contains(where: moveResize.contains) else { continue }
            for (it, name) in zip(items, titles) where top.contains(name) {
                guard let sub = sub else { return it }
                if let m = children(it).first, let x = children(m).first(where: { sub.contains(title($0)) }) { return x }
            }
            return nil
        }
        return nil
    }
}

/// 윈도우 서버에서 창 위치 읽기. 앱을 거치지 않아서, 시스템 애니메이션 중에 읽어도 그 앱의 그리기를 방해하지 않음.
/// (AX 로 읽으면 앱 메인 스레드가 답해야 해서, 크롬처럼 무거운 앱은 애니메이션 끝부분이 끊길 수 있음)
enum WS {
    static func windowID(pid: pid_t, frame: CGRect) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for d in list where (d[kCGWindowOwnerPID as String] as? pid_t) == pid && (d[kCGWindowLayer as String] as? Int) == 0 {
            if let bd = d[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd),
               Geo.same(r, frame, tol: 2), let n = d[kCGWindowNumber as String] as? Int { return CGWindowID(n) }
        }
        return nil
    }
    static func frame(_ id: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let d = list.first, let bd = d[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bd)
    }
}
