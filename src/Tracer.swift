// 움직임 기록 (문제 확인용, 메뉴에서 켬): 동작마다 0.9초 동안 창 위치를 화면 프레임마다 윈도우 서버에서 읽어
// ~/Library/Logs/Tangram-trace.log 에 남김. 앱을 거치지 않아서 기록이 움직임에 영향을 주지 않음.
import AppKit
import QuartzCore

final class Tracer {
    static let shared = Tracer()
    static var enabled: Bool {
        get { Prefs.store.bool(forKey: "trace") }
        set { Prefs.store.set(newValue, forKey: "trace") }
    }
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Tangram-trace.log")
    private var timer: Timer?
    private var keyMonitor: Any?

    /// 비교용: macOS 기본 단축키(fn+Ctrl+방향키 등)로 옮길 때도 같은 방식으로 기록
    func watchSystemKeys() {
        keyMonitor.map(NSEvent.removeMonitor); keyMonitor = nil
        guard Tracer.enabled else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { e in
            let f = e.modifierFlags
            guard f.contains(.control), f.contains(.function), !f.contains(.command), [123, 124, 125, 126, 3].contains(Int(e.keyCode)) else { return }
            guard let t = AX.focused(), let fr = AX.frame(t.win) else { return }
            let name = NSRunningApplication(processIdentifier: t.pid)?.localizedName ?? "?"
            let key = [123: "←", 124: "→", 125: "↓", 126: "↑", 3: "F"][Int(e.keyCode)] ?? "?"
            Tracer.shared.record(wid: WS.windowID(pid: t.pid, frame: fr), label: "\(name) macOS fn+Ctrl+\(key)", to: .zero)
        }
    }

    func record(wid: CGWindowID?, label: String, to: CGRect) {
        guard Tracer.enabled, let wid else { return }
        timer?.invalidate()
        let t0 = CACurrentMediaTime()
        var lines = ["# \(Date()) \(label) target \(Int(to.minX)),\(Int(to.minY)) \(Int(to.width))x\(Int(to.height))"]
        var last: CGRect?
        let tm = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] tm in
            let t = CACurrentMediaTime() - t0
            if let f = WS.frame(wid), f != last {
                lines.append(String(format: "%6.1f %5d %5d %5d %5d", t * 1000, Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)))
                last = f
            }
            if t > 0.9 {
                tm.invalidate(); self?.timer = nil
                Tracer.append(lines.joined(separator: "\n") + "\n")
            }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    static func append(_ s: String) {
        let d = Data(s.utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(d); try? h.close() }
        else { try? d.write(to: url) }
    }
}
