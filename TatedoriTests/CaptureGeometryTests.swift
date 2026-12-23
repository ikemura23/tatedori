import XCTest

final class CaptureGeometryTests: XCTestCase {
    func testSourceRectOnMainScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(CaptureGeometry.sourceRect(for: CGRect(x: 100, y: 82, width: 450, height: 800), screenFrame: screen),
                       CGRect(x: 100, y: 100, width: 450, height: 800))
    }

    func testSourceRectOnSecondaryScreens() {
        // 左下にずれた外部ディスプレイ
        let left = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        XCTAssertEqual(CaptureGeometry.sourceRect(for: CGRect(x: -1900, y: -200, width: 450, height: 800), screenFrame: left),
                       CGRect(x: 20, y: 280, width: 450, height: 800))
        // 上に置いた外部ディスプレイ
        let above = CGRect(x: 200, y: 982, width: 2560, height: 1440)
        XCTAssertEqual(CaptureGeometry.sourceRect(for: CGRect(x: 200, y: 1622, width: 450, height: 800), screenFrame: above),
                       CGRect(x: 0, y: 0, width: 450, height: 800))
    }

    private let retina = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let external = CGRect(x: -1920, y: -200, width: 1920, height: 1080)

    private func assertValid(_ rect: CGRect, in screen: CGRect, scale: CGFloat, line: UInt = #line) {
        XCTAssertEqual(rect.width * 16, rect.height * 9, accuracy: 0.0001, line: line)
        XCTAssertTrue(screen.contains(rect), "\(rect)", line: line)
        for value in [rect.minX, rect.minY, rect.width, rect.height] {
            XCTAssertEqual(value * scale, (value * scale).rounded(), accuracy: 0.0001, line: line)
        }
    }

    func testFittedStaysInsideScreen() {
        for (screen, scale) in [(retina, CGFloat(2)), (external, 1), (CGRect(x: 0, y: 0, width: 1080, height: 1920), 1)] {
            for rect in [CGRect(x: -9999, y: -9999, width: 10, height: 10),
                         CGRect(x: 9999, y: 9999, width: 9999, height: 9999),
                         CGRect(x: 10.3, y: 20.7, width: 333.3, height: 1)] {
                assertValid(CaptureGeometry.fitted(rect, in: screen, scale: scale), in: screen, scale: scale)
            }
            assertValid(CaptureGeometry.defaultRect(in: screen, scale: scale), in: screen, scale: scale)
        }
    }

    func testPortraitScreenKeepsBorderReachable() {
        let screen = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let rect = CaptureGeometry.fitted(screen, in: screen, scale: 1)
        XCTAssertLessThanOrEqual(rect.width, 1080 - CaptureGeometry.border * 2)
    }

    func testResizeKeepsOppositeCorner() {
        let start = CaptureGeometry.fitted(CGRect(x: 500, y: 200, width: 270, height: 480), in: retina, scale: 2)
        for corner in CaptureGeometry.Corner.allCases {
            for offset in [CGPoint(x: 60, y: 60), CGPoint(x: -40, y: -90), CGPoint(x: 5000, y: 5000), CGPoint(x: -5000, y: -5000)] {
                let from = corner.point(of: start)
                let rect = CaptureGeometry.resized(start, corner: corner,
                                                   to: CGPoint(x: from.x + offset.x, y: from.y + offset.y),
                                                   in: retina, scale: 2)
                assertValid(rect, in: retina, scale: 2)
                XCTAssertGreaterThanOrEqual(rect.width, CaptureGeometry.minimumWidth)
                XCTAssertEqual(corner.opposite.point(of: rect), corner.opposite.point(of: start))
            }
        }
    }

    func testPanelAvoidsFrameWhenThereIsRoom() {
        let size = CGSize(width: 200, height: 80)
        for x in [CGFloat(0), 500, 1062] {
            let rect = CGRect(x: x, y: 100, width: 450, height: 800)
            let origin = CaptureGeometry.panelOrigin(size: size, around: rect, visibleFrame: retina)
            XCTAssertFalse(CGRect(origin: origin, size: size).intersects(rect.insetBy(dx: -8, dy: -8)))
        }
        // 余白がなければ重ねるが、画面の外には出さない
        let small = CGRect(x: 0, y: 0, width: 500, height: 800)
        let origin = CaptureGeometry.panelOrigin(size: size, around: CGRect(x: 25, y: 0, width: 450, height: 800), visibleFrame: small)
        XCTAssertTrue(small.contains(CGRect(origin: origin, size: size)))
    }
}
