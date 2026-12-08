// 직접 옮길 때의 움직임 곡선. macOS 기본 타일링 애니메이션을 재 보니 감쇠 스프링이라,
// 곡선 계산은 시스템 스프링 API(SwiftUI.Spring)에 맡기고 화면 주사율(CADisplayLink)에 맞춰 한 프레임씩 그림.
// 값 바꾸기: Prefs.animMs(스프링 duration) · Prefs.bounce(탄성) — Spring(duration:bounce:) 그대로.
import AppKit
import QuartzCore
import SwiftUI

final class SpringMotion: NSObject {
    /// 기본 타일링과 가장 비슷한 값: duration 0.24, bounce 0 (측정 곡선과 오차 약 3%)
    static var current: Spring { Spring(duration: max(0.05, Prefs.animMs / 1000), bounce: Prefs.bounce) }

    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var spring = Spring()
    private var step: ((Double) -> Void)?
    private var finish: (() -> Void)?

    /// step(진행률 0→1, bounce 가 있으면 1을 살짝 넘을 수 있음), 끝나면 done
    func run(step: @escaping (Double) -> Void, done: @escaping () -> Void) {
        complete()                                  // 앞 움직임이 안 끝났으면 바로 마무리
        spring = SpringMotion.current
        self.step = step; finish = done
        start = CACurrentMediaTime()
        step(0)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let t = CACurrentMediaTime() - start
        let v = spring.value(target: 1.0, initialVelocity: 0, time: t)
        let vel = spring.velocity(target: 1.0, initialVelocity: 0, time: t)
        let settled = t >= spring.settlingDuration || (t > 0.05 && abs(1 - v) < 0.002 && abs(vel) < 0.05)
        step?(settled ? 1 : v)
        if settled { complete() }
    }

    func complete() {
        link?.invalidate(); link = nil
        let f = finish; finish = nil; step = nil
        f?()
    }

    static func lerp(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
        let k = CGFloat(p)
        return CGRect(x: a.minX + (b.minX - a.minX) * k, y: a.minY + (b.minY - a.minY) * k,
                      width: a.width + (b.width - a.width) * k, height: a.height + (b.height - a.height) * k)
    }
}
