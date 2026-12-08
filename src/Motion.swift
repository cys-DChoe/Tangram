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
    private var end: Double = 0.25        // 이 시간에 정확히 1 에 도착
    private var residual: Double = 0      // end 시점에 스프링이 아직 못 간 남은 거리
    private var step: ((Double) -> Void)?
    private var finish: (() -> Void)?

    /// step(진행률 0→1, bounce 가 있으면 1을 살짝 넘을 수 있음), 끝나면 done
    func run(step: @escaping (Double) -> Void, done: @escaping () -> Void) {
        complete()                                  // 앞 움직임이 안 끝났으면 바로 마무리
        spring = SpringMotion.current
        (end, residual) = SpringMotion.cut(spring)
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
        if t >= end { step?(1); complete(); return }
        step?(SpringMotion.progress(spring, t, end: end, residual: residual))
    }

    func complete() {
        link?.invalidate(); link = nil
        let f = finish; finish = nil; step = nil
        f?()
    }

    /// 스프링 꼬리 자르기.
    /// 스프링은 끝에서 점점 느려져서 0.98 → 1 의 마지막 2%(1237px 이동이면 약 25px)를 100ms 넘게 1~5px씩 기어감 → 멈추기 직전 걸리는 느낌.
    /// 남은 거리가 1% 안으로 들어와 다시 안 벗어나는 시간(end)을 찾고, 그때 남은 거리(residual)를 처음부터 조금씩 나눠 더해서
    /// 곡선 모양은 그대로, end 에 정확히 1 에 닿게 함. (duration 0.24 → 약 0.25초에 끝, 예전엔 0.32초)
    static let cutTolerance = 0.01
    static func cut(_ s: Spring) -> (end: Double, residual: Double) {
        var t = s.settlingDuration
        while t > 0.01, abs(1 - s.value(target: 1.0, initialVelocity: 0, time: t)) < cutTolerance { t -= 0.001 }
        let end = max(0.02, t + 0.001)
        return (end, 1 - s.value(target: 1.0, initialVelocity: 0, time: end))
    }
    static func progress(_ s: Spring, _ t: Double, end: Double, residual: Double) -> Double {
        if t >= end { return 1 }
        let x = t / end
        return s.value(target: 1.0, initialVelocity: 0, time: t) + residual * x * x   // 남은 거리를 뒤쪽에 몰아서(가속) 더함
    }

    /// 픽셀에 맞춘 중간 위치. 네 변을 각각 반올림함.
    /// (CGRect.integral 은 왼쪽은 내림·오른쪽은 올림이라, 소수점 위치에 따라 폭이 프레임마다 ±1 바뀌어 가장자리가 떨림)
    static func lerpPixel(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
        let r = lerp(a, b, p)
        let x0 = r.minX.rounded(), y0 = r.minY.rounded(), x1 = r.maxX.rounded(), y1 = r.maxY.rounded()
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    static func lerp(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
        let k = CGFloat(p)
        return CGRect(x: a.minX + (b.minX - a.minX) * k, y: a.minY + (b.minY - a.minY) * k,
                      width: a.width + (b.width - a.width) * k, height: a.height + (b.height - a.height) * k)
    }
}
