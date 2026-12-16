import XCTest
import UIKit
@testable import SlideSnap
import SlideSnapModels

/// 장표 돌리기 — 원본 파일은 그대로 두고 돌린 횟수만 적는다.
final class RotationTests: XCTestCase {

    private let quad = Quad(
        topLeft: CGPoint(x: 0.1, y: 0.2),
        topRight: CGPoint(x: 0.9, y: 0.15),
        bottomRight: CGPoint(x: 0.85, y: 0.8),
        bottomLeft: CGPoint(x: 0.12, y: 0.75)
    )

    func test_네_번_돌리면_제자리다() {
        var turned = quad
        for _ in 0..<4 { turned = turned.rotatedClockwise() }
        XCTAssertEqual(turned.topLeft.x, quad.topLeft.x, accuracy: 1e-9)
        XCTAssertEqual(turned.topLeft.y, quad.topLeft.y, accuracy: 1e-9)
        XCTAssertEqual(turned.bottomRight.x, quad.bottomRight.x, accuracy: 1e-9)
        XCTAssertEqual(turned.bottomRight.y, quad.bottomRight.y, accuracy: 1e-9)
    }

    func test_돌리면_왼쪽_아래가_왼쪽_위가_된다() {
        let turned = Quad.full.rotatedClockwise()
        XCTAssertEqual(turned, .full)   // 전체 영역은 돌려도 전체 영역이다

        let once = quad.rotatedClockwise()
        // 왼쪽 아래 (0.12, 0.75) → (1 - 0.75, 0.12)
        XCTAssertEqual(once.topLeft.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(once.topLeft.y, 0.12, accuracy: 1e-9)
        // 돌린 뒤에도 왼쪽 위는 왼쪽 · 위에 있다
        XCTAssertLessThan(once.topLeft.x, once.topRight.x)
        XCTAssertLessThan(once.topLeft.y, once.bottomLeft.y)
    }

    func test_돌려도_원본_파일은_바뀌지_않는다() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // 가로 400 × 세로 200 사진
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        }
        let slide = try XCTUnwrap(SlideFactory.makeSlide(from: photo, in: directory))
        let originalURL = directory.appendingPathComponent(slide.originalFile)
        let before = try Data(contentsOf: originalURL)

        let once = try XCTUnwrap(SlideFactory.rotate(slide: slide, in: directory))
        XCTAssertEqual(once.quarterTurns, 1)
        XCTAssertEqual(try Data(contentsOf: originalURL), before)
        XCTAssertEqual(once.autoDetected, slide.autoDetected)

        // 보정본은 세로로 선다
        if slide.corners == nil {
            let corrected = try XCTUnwrap(UIImage(contentsOfFile: directory.appendingPathComponent(once.correctedFile).path))
            XCTAssertEqual(corrected.size, CGSize(width: 200, height: 400))
        }

        var turned = once
        for _ in 0..<3 { turned = try XCTUnwrap(SlideFactory.rotate(slide: turned, in: directory)) }
        XCTAssertEqual(turned.quarterTurns, 0)
        XCTAssertEqual(turned.rotation, 0)
        XCTAssertEqual(try Data(contentsOf: originalURL), before)
    }
}
