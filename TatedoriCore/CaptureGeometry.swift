import CoreGraphics

/// 枠とパネルの座標計算。矩形はとくに断りがなければAppKitの座標(左下原点、ポイント)。
///
/// 枠の大きさは「9×16を1画素単位で整数倍したもの」に限る。
/// こうすると比率が正確に9:16になり、枠の端がディスプレイの画素の境目にそろう。
enum CaptureGeometry {
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }

        func point(of rect: CGRect) -> CGPoint {
            CGPoint(x: isLeft ? rect.minX : rect.maxX, y: isTop ? rect.maxY : rect.minY)
        }

        var opposite: Corner {
            switch self {
            case .topLeft: return .bottomRight
            case .topRight: return .bottomLeft
            case .bottomLeft: return .topRight
            case .bottomRight: return .topLeft
            }
        }
    }

    /// 枠線の太さ。録画範囲の外側に描く。
    static let border: CGFloat = 8
    static let minimumWidth: CGFloat = 180

    /// AppKitのグローバル座標を、ディスプレイの左上を原点とするsourceRectに変換する。
    static func sourceRect(for rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX,
               y: screenFrame.maxY - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// 初期位置。ディスプレイの中央に、高さの8割で置く。
    static func defaultRect(in screen: CGRect, scale: CGFloat) -> CGRect {
        let size = fittedSize(width: screen.height * 0.8 * 9 / 16, in: screen, scale: scale)
        return clamped(CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                              width: size.width, height: size.height), in: screen, scale: scale)
    }

    /// 比率と画素の境目をそろえ、ディスプレイ内に収める。
    static func fitted(_ rect: CGRect, in screen: CGRect, scale: CGFloat) -> CGRect {
        clamped(CGRect(origin: rect.origin, size: fittedSize(width: rect.width, in: screen, scale: scale)),
                in: screen, scale: scale)
    }

    /// cornerをpointまでドラッグしたときの矩形。反対側の角は動かさない。
    static func resized(_ rect: CGRect, corner: Corner, to point: CGPoint,
                        in screen: CGRect, scale: CGFloat) -> CGRect {
        let anchor = corner.opposite.point(of: rect)
        let wantedWidth = max(corner.isLeft ? anchor.x - point.x : point.x - anchor.x,
                              (corner.isTop ? point.y - anchor.y : anchor.y - point.y) * 9 / 16)
        let roomX = corner.isLeft ? anchor.x - screen.minX : screen.maxX - anchor.x
        let roomY = corner.isTop ? screen.maxY - anchor.y : anchor.y - screen.minY
        let size = fittedSize(width: min(wantedWidth, roomX, roomY * 9 / 16), in: screen, scale: scale)
        let resized = CGRect(x: corner.isLeft ? anchor.x - size.width : anchor.x,
                             y: corner.isTop ? anchor.y : anchor.y - size.height,
                             width: size.width, height: size.height)
        return clamped(resized, in: screen, scale: scale)
    }

    /// パネルの左下の位置。枠の右、左、下、上の順に余白を探し、なければ枠の下端に重ねる。
    static func panelOrigin(size: CGSize, around rect: CGRect, visibleFrame: CGRect) -> CGPoint {
        let gap = border + 8
        let x = min(max(rect.midX - size.width / 2, visibleFrame.minX), visibleFrame.maxX - size.width)
        let y = min(max(rect.minY, visibleFrame.minY), visibleFrame.maxY - size.height)
        let candidates = [
            CGPoint(x: rect.maxX + gap, y: y),
            CGPoint(x: rect.minX - gap - size.width, y: y),
            CGPoint(x: x, y: rect.minY - gap - size.height),
            CGPoint(x: x, y: rect.maxY + gap),
        ]
        return candidates.first { visibleFrame.contains(CGRect(origin: $0, size: size)) }
            ?? CGPoint(x: x, y: min(max(rect.minY + gap, visibleFrame.minY), visibleFrame.maxY - size.height))
    }

    private static func fittedSize(width: CGFloat, in screen: CGRect, scale: CGFloat) -> CGSize {
        // 縦長のディスプレイで枠線がすべて画面外に出ると動かせなくなるので、左右は枠線の分を残す。
        let maximum = min(screen.width - border * 2, screen.height * 9 / 16)
        let units = (min(max(width, minimumWidth), maximum) / 9 * scale + 0.001).rounded(.down)
        return CGSize(width: units * 9 / scale, height: units * 16 / scale)
    }

    private static func clamped(_ rect: CGRect, in screen: CGRect, scale: CGFloat) -> CGRect {
        var origin = CGPoint(x: (rect.minX * scale).rounded() / scale, y: (rect.minY * scale).rounded() / scale)
        origin.x = min(max(origin.x, screen.minX), screen.maxX - rect.width)
        origin.y = min(max(origin.y, screen.minY), screen.maxY - rect.height)
        return CGRect(origin: origin, size: rect.size)
    }
}
