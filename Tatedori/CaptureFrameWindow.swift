import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
    }
}

/// 録画範囲を示す9:16の枠。枠線は録画範囲の外側に描く。
///
/// 枠の内側は完全に透明なので、クリックは下のアプリに届く。
/// `ignoresMouseEvents`に一度でも値を入れるとこの挙動が失われるため、触らないこと。
final class CaptureFrameWindow: NSPanel {
    private static let defaultsKey = "captureFrame"

    private(set) var captureRect = CGRect.zero
    private(set) var captureScreen: NSScreen
    /// 録画中はtrueにして、移動とリサイズを禁止する。
    var isLocked = false {
        didSet { if oldValue, !isLocked { restore() } }
    }
    var onChange: (() -> Void)?

    init() {
        captureScreen = NSScreen.main ?? NSScreen.screens[0]
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = CaptureFrameView()
        restore()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    override var canBecomeKey: Bool { false }

    // メニューバーを避ける自動調整を止め、画面の端まで置けるようにする。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func setCaptureRect(_ rect: CGRect, on screen: NSScreen) {
        captureRect = rect
        captureScreen = screen
        setFrame(rect.insetBy(dx: -CaptureGeometry.border, dy: -CaptureGeometry.border), display: true)
        onChange?()
    }

    func save() {
        UserDefaults.standard.set(NSStringFromRect(captureRect), forKey: Self.defaultsKey)
    }

    /// 保存した位置に戻す。そのディスプレイがなければメインディスプレイに収める。
    private func restore() {
        let saved = UserDefaults.standard.string(forKey: Self.defaultsKey).map(NSRectFromString) ?? .zero
        let main = NSScreen.screens.first ?? captureScreen
        guard saved.width > 0 else {
            return setCaptureRect(CaptureGeometry.defaultRect(in: main.frame, scale: main.backingScaleFactor), on: main)
        }
        func overlap(_ screen: NSScreen) -> CGFloat {
            let area = screen.frame.intersection(saved)
            return area.isNull ? 0 : area.width * area.height
        }
        let best = NSScreen.screens.max { overlap($0) < overlap($1) }
        let screen = best.flatMap { overlap($0) > 0 ? $0 : nil } ?? main
        setCaptureRect(CaptureGeometry.fitted(saved, in: screen.frame, scale: screen.backingScaleFactor), on: screen)
    }

    @objc private func screensChanged() {
        // 録画中は動かさず、終わってから合わせ直す。
        if !isLocked { restore() }
    }
}

private final class CaptureFrameView: NSView {
    private enum Drag {
        case move(offset: CGPoint)
        case resize(CaptureGeometry.Corner, offset: CGPoint)
    }

    /// 角として扱う長さ。
    private let cornerLength: CGFloat = 28
    private var drag: Drag?
    private var frameWindow: CaptureFrameWindow? { window as? CaptureFrameWindow }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let ring = NSBezierPath(rect: bounds)
        ring.append(NSBezierPath(rect: bounds.insetBy(dx: CaptureGeometry.border, dy: CaptureGeometry.border)))
        ring.windingRule = .evenOdd
        ring.addClip()
        NSColor.systemRed.withAlphaComponent(0.7).setFill()
        bounds.fill()
        NSColor.white.setFill()
        for corner in CaptureGeometry.Corner.allCases { cornerRect(corner).fill() }
    }

    private func cornerRect(_ corner: CaptureGeometry.Corner) -> CGRect {
        CGRect(x: corner.isLeft ? 0 : bounds.maxX - cornerLength,
               y: corner.isTop ? bounds.maxY - cornerLength : 0,
               width: cornerLength, height: cornerLength)
    }

    override func mouseDown(with event: NSEvent) {
        guard let frameWindow, !frameWindow.isLocked else { return }
        let mouse = NSEvent.mouseLocation
        let rect = frameWindow.captureRect
        let local = convert(event.locationInWindow, from: nil)
        if let corner = CaptureGeometry.Corner.allCases.first(where: { cornerRect($0).contains(local) }) {
            let point = corner.point(of: rect)
            drag = .resize(corner, offset: CGPoint(x: point.x - mouse.x, y: point.y - mouse.y))
        } else {
            drag = .move(offset: CGPoint(x: rect.minX - mouse.x, y: rect.minY - mouse.y))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let frameWindow, let drag, !frameWindow.isLocked else { return }
        let mouse = NSEvent.mouseLocation
        var rect = frameWindow.captureRect
        switch drag {
        case .move(let offset):
            // マウスのあるディスプレイへ移す。2つのディスプレイにまたがることはない。
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? frameWindow.captureScreen
            rect.origin = CGPoint(x: mouse.x + offset.x, y: mouse.y + offset.y)
            frameWindow.setCaptureRect(
                CaptureGeometry.fitted(rect, in: screen.frame, scale: screen.backingScaleFactor), on: screen)
        case .resize(let corner, let offset):
            let screen = frameWindow.captureScreen
            frameWindow.setCaptureRect(
                CaptureGeometry.resized(rect, corner: corner,
                                        to: CGPoint(x: mouse.x + offset.x, y: mouse.y + offset.y),
                                        in: screen.frame, scale: screen.backingScaleFactor), on: screen)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if drag != nil { frameWindow?.save() }
        drag = nil
    }
}
