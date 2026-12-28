import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Mouse / trackpad click-drag and mouse wheel scrolling

/// Kept so existing call sites compile. Pointer drag scrolling is handled once for the whole window by
/// `PointerInputHost` below, so rows and lists no longer need to opt in one by one.
extension View {
    func pointerDragScroll() -> some View { self }
}

// On the Mac the scroll views scroll natively: `PointerInputHost` there (Platform/MacInput.swift) does nothing.
#if canImport(UIKit)
/// Put once on the app's root view. It installs recognizers on the window that let a mouse or trackpad
/// click-drag scroll whatever scroll view is under the pointer, like a finger does, and that make a mouse wheel
/// scroll the way it does in a web browser: a useful distance per notch, with a glide that eases to a stop.
/// Two-finger trackpad scrolling is left to iPadOS, which already has its own momentum.
///
/// Why one recognizer on the window and not a tweak to each UIScrollView's own pan: widening a scroll view's
/// pan to indirect pointers only reached the scroll views that opted in (so some rows dragged and others did not),
/// and it made the scroll view hold or swallow plain clicks. This recognizer only begins once the pointer has
/// actually moved, so a click without movement is never touched, and it hands the touch back to nothing: once it
/// begins, the click is cancelled for the control under it, which is what a drag should do.
struct PointerInputHost: UIViewRepresentable {
    func makeUIView(context: Context) -> HostView { HostView() }
    func updateUIView(_ uiView: HostView, context: Context) {}

    final class HostView: UIView {
        private var driver: PointerScrollDriver?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            if driver?.window !== window {
                driver?.uninstall()
                driver = PointerScrollDriver(window: window)
            }
        }
    }
}

@MainActor
final class PointerScrollDriver: NSObject, UIGestureRecognizerDelegate {
    private(set) weak var window: UIWindow?

    private let pan = UIPanGestureRecognizer()
    /// Reports a finger touching down, without ever taking the touch, so the app knows the last input was touch.
    private let touchProbe = UILongPressGestureRecognizer()

    private enum Axis { case horizontal, vertical }
    private weak var pending: UIScrollView?
    private var pendingAxis: Axis = .vertical
    private weak var target: UIScrollView?
    private var axis: Axis = .vertical
    private var startOffset: CGPoint = .zero

    private var link: CADisplayLink?
    private var momentumVelocity: CGFloat = 0
    private var lastTick: CFTimeInterval = 0

    // Mouse wheel
    private let wheel = UIPanGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    private var pointer: CGPoint?
    private weak var wheelPending: UIScrollView?
    private var wheelPendingAxis: Axis = .vertical
    private weak var wheelScroll: UIScrollView?
    private var wheelAxis: Axis = .vertical
    /// Offset still to travel. A distance, not a destination, so a relayout mid-glide (the sidebar folding) is harmless.
    private var wheelRemaining: CGFloat = 0
    private var glideLink: CADisplayLink?
    private var glideTick: CFTimeInterval = 0
    private var lastNotch: CFTimeInterval = 0

    /// Tuning. The system's wheel distance is multiplied by `wheelGain`, and a notch on its own moves at least
    /// `minNotch` points. Events closer together than `notchGap` skip the minimum, so high-resolution wheels that
    /// send a stream of tiny steps don't race. `glideTime` is the easing time constant: larger glides longer.
    private static let wheelGain: CGFloat = 3
    private static let minNotch: CGFloat = 90
    private static let notchGap: CFTimeInterval = 0.05
    private static let glideTime: Double = 0.12

    init(window: UIWindow) {
        self.window = window
        super.init()

        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.delegate = self
        window.addGestureRecognizer(pan)

        touchProbe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        touchProbe.minimumPressDuration = 0
        touchProbe.cancelsTouchesInView = false
        touchProbe.delaysTouchesBegan = false
        touchProbe.delaysTouchesEnded = false
        touchProbe.addTarget(self, action: #selector(handleTouch(_:)))
        touchProbe.delegate = self
        window.addGestureRecognizer(touchProbe)

        // Wheel notches only: no touches, and not the trackpad's continuous scrolling.
        wheel.allowedScrollTypesMask = .discrete
        wheel.allowedTouchTypes = []
        wheel.addTarget(self, action: #selector(handleWheel(_:)))
        wheel.delegate = self
        window.addGestureRecognizer(wheel)

        hover.cancelsTouchesInView = false
        hover.addTarget(self, action: #selector(handleHover(_:)))
        hover.delegate = self
        window.addGestureRecognizer(hover)
    }

    func uninstall() {
        stopMomentum()
        stopGlide()
        window?.removeGestureRecognizer(wheel)
        window?.removeGestureRecognizer(hover)
        window?.removeGestureRecognizer(pan)
        window?.removeGestureRecognizer(touchProbe)
    }

    // MARK: Delegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        if gestureRecognizer === wheel, let pointer { claimWheel(at: pointer) }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === wheel { return shouldBeginWheel() }
        guard gestureRecognizer === pan, let window else { return true }
        let t: CGPoint = pan.translation(in: window)
        let dir: Axis = abs(t.x) > abs(t.y) ? Axis.horizontal : Axis.vertical
        var view: UIView? = window.hitTest(pan.location(in: window), with: nil)
        while let v = view {
            if let scroll = v as? UIScrollView, canScroll(scroll, dir) {
                pending = scroll
                pendingAxis = dir
                return true
            }
            view = v.superview
        }
        // Nothing under the pointer scrolls that way (a slider, a button, empty space): leave the drag alone.
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === touchProbe || other === touchProbe
            || gestureRecognizer === hover || other === hover
    }

    // MARK: Scrolling

    @objc private func handleTouch(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        // A finger takes over from any glide still running.
        stopMomentum()
        stopGlide()
        if InputState.shared.pointerActive { InputState.shared.pointerActive = false }
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            stopMomentum()
            stopGlide()
            target = pending
            axis = pendingAxis
            startOffset = target?.contentOffset ?? .zero
        case .changed:
            guard let scroll = target else { return }
            let space: UIView? = scroll.superview ?? window
            let t: CGPoint = g.translation(in: space)
            var o = startOffset
            switch axis {
            case .horizontal: o.x = clamp(startOffset.x - t.x, scroll, .horizontal)
            case .vertical: o.y = clamp(startOffset.y - t.y, scroll, .vertical)
            }
            scroll.setContentOffset(o, animated: false)
        case .ended:
            guard let scroll = target else { return }
            let space: UIView? = scroll.superview ?? window
            let v: CGPoint = g.velocity(in: space)
            let along: CGFloat = axis == .horizontal ? v.x : v.y
            finish(scroll, velocity: -along)
        default:
            target = nil
        }
    }

    // MARK: Mouse wheel

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        guard let window, g.state == .began || g.state == .changed else { return }
        let p: CGPoint = g.location(in: window)
        pointer = p
        claimWheel(at: p)
    }

    /// Stops the scroll views under the pointer from handling wheel notches themselves, so `wheel` gets them.
    /// Their trackpad and finger scrolling are unchanged.
    private func claimWheel(at point: CGPoint) {
        var view: UIView? = window?.hitTest(point, with: nil)
        while let v = view {
            if let s = v as? UIScrollView, !(s is UITextView), !s.isPagingEnabled,
               s.panGestureRecognizer.allowedScrollTypesMask != .continuous {
                s.panGestureRecognizer.allowedScrollTypesMask = .continuous
            }
            view = v.superview
        }
    }

    private func shouldBeginWheel() -> Bool {
        guard let window else { return false }
        let point: CGPoint = wheel.location(in: window)
        claimWheel(at: point)
        let t: CGPoint = wheel.translation(in: window)
        let dir: Axis = abs(t.x) > abs(t.y) ? Axis.horizontal : Axis.vertical
        let along: CGFloat = dir == .horizontal ? t.x : t.y
        var view: UIView? = window.hitTest(point, with: nil)
        while let v = view {
            // As in a browser, a list that is already at its end hands the wheel to the page around it.
            if let s = v as? UIScrollView, !s.isPagingEnabled, canScroll(s, dir), hasRoom(s, dir, towards: -along) {
                wheelPending = s
                wheelPendingAxis = dir
                return true
            }
            view = v.superview
        }
        return false
    }

    private func hasRoom(_ s: UIScrollView, _ a: Axis, towards delta: CGFloat) -> Bool {
        let r: ClosedRange<CGFloat> = range(s, a)
        let current: CGFloat = a == .horizontal ? s.contentOffset.x : s.contentOffset.y
        return delta > 0 ? current < r.upperBound - 0.5 : current > r.lowerBound + 0.5
    }

    @objc private func handleWheel(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            stopMomentum()
            if wheelScroll !== wheelPending || wheelAxis != wheelPendingAxis {
                stopGlide()
                wheelScroll = wheelPending
                wheelAxis = wheelPendingAxis
            }
            addNotch(g)
        case .changed, .ended:
            addNotch(g)
        default:
            break
        }
    }

    private func addNotch(_ g: UIPanGestureRecognizer) {
        guard let scroll = wheelScroll else { return }
        let t: CGPoint = g.translation(in: window)
        g.setTranslation(.zero, in: window)
        let raw: CGFloat = wheelAxis == .horizontal ? t.x : t.y
        guard raw != 0 else { return }

        let now = CACurrentMediaTime()
        var step: CGFloat = abs(raw) * Self.wheelGain
        if now - lastNotch > Self.notchGap { step = max(step, Self.minNotch) }
        lastNotch = now

        let delta: CGFloat = raw > 0 ? -step : step
        // Turning the wheel the other way reverses at once.
        if delta * wheelRemaining < 0 { wheelRemaining = 0 }
        let page: CGFloat = wheelAxis == .horizontal ? scroll.bounds.width : scroll.bounds.height
        let limit: CGFloat = max(page * 2, Self.minNotch)
        wheelRemaining = min(max(wheelRemaining + delta, -limit), limit)

        guard glideLink == nil else { return }
        glideTick = now
        let l = CADisplayLink(target: self, selector: #selector(glide))
        l.add(to: .main, forMode: .common)
        glideLink = l
    }

    @objc private func glide() {
        // A trackpad or finger scroll starting on the same view wins.
        guard let scroll = wheelScroll, scroll.window != nil, !scroll.isTracking, !scroll.isDragging else {
            stopGlide()
            return
        }
        let now = CACurrentMediaTime()
        let dt: Double = min(now - glideTick, 1.0 / 30.0)
        glideTick = now

        let last: Bool = abs(wheelRemaining) < 0.5
        let move: CGFloat = last ? wheelRemaining : wheelRemaining * CGFloat(1 - exp(-dt / Self.glideTime))
        var o = scroll.contentOffset
        let current: CGFloat = wheelAxis == .horizontal ? o.x : o.y
        let next: CGFloat = clamp(current + move, scroll, wheelAxis)
        if wheelAxis == .horizontal { o.x = next } else { o.y = next }
        scroll.setContentOffset(o, animated: false)
        wheelRemaining -= move
        if last || next != current + move { stopGlide() }
    }

    private func stopGlide() {
        glideLink?.invalidate()
        glideLink = nil
        wheelRemaining = 0
    }

    private func canScroll(_ s: UIScrollView, _ a: Axis) -> Bool {
        guard s.isScrollEnabled, !(s is UITextView) else { return false }
        let r: ClosedRange<CGFloat> = range(s, a)
        return r.upperBound - r.lowerBound > 1
    }

    private func range(_ s: UIScrollView, _ a: Axis) -> ClosedRange<CGFloat> {
        let i = s.adjustedContentInset
        switch a {
        case .horizontal:
            let lo = -i.left
            return lo...max(s.contentSize.width + i.right - s.bounds.width, lo)
        case .vertical:
            let lo = -i.top
            return lo...max(s.contentSize.height + i.bottom - s.bounds.height, lo)
        }
    }

    private func clamp(_ v: CGFloat, _ s: UIScrollView, _ a: Axis) -> CGFloat {
        let r = range(s, a)
        return min(max(v, r.lowerBound), r.upperBound)
    }

    // MARK: Release

    private func finish(_ scroll: UIScrollView, velocity: CGFloat) {
        if scroll.isPagingEnabled {
            let size = axis == .horizontal ? scroll.bounds.width : scroll.bounds.height
            guard size > 0 else { return }
            let current = axis == .horizontal ? scroll.contentOffset.x : scroll.contentOffset.y
            let page = ((current + velocity * 0.12) / size).rounded()
            var o = scroll.contentOffset
            if axis == .horizontal { o.x = clamp(page * size, scroll, .horizontal) } else { o.y = clamp(page * size, scroll, .vertical) }
            scroll.setContentOffset(o, animated: true)
            return
        }
        guard abs(velocity) > 80 else { return }
        momentumVelocity = velocity
        lastTick = CACurrentMediaTime()
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        guard let scroll = target else { stopMomentum(); return }
        let now = CACurrentMediaTime()
        let dt: CGFloat = CGFloat(min(now - lastTick, 1.0 / 30.0))
        lastTick = now
        var o = scroll.contentOffset
        let current = axis == .horizontal ? o.x : o.y
        let a: Axis = axis
        let proposed: CGFloat = current + momentumVelocity * dt
        let next: CGFloat = clamp(proposed, scroll, a)
        if axis == .horizontal { o.x = next } else { o.y = next }
        scroll.setContentOffset(o, animated: false)
        // UIScrollView's normal deceleration: 0.998 per millisecond.
        let decay: Double = pow(0.998, Double(dt) * 1000.0)
        momentumVelocity *= CGFloat(decay)
        if abs(momentumVelocity) < 20 || next == current { stopMomentum() }
    }

    private func stopMomentum() {
        link?.invalidate()
        link = nil
        momentumVelocity = 0
    }
}
#endif
