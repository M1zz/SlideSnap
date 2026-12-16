import XCTest
import CoreImage
@testable import SlideScanning

final class GrayImageTests: XCTestCase {
    /// 첫 줄이 그림의 위쪽이어야 한다(정규화 좌표와 같은 방향).
    func testRowsRunTopToBottom() {
        // CI 는 왼쪽 아래 원점: 위쪽 절반(y 50...100)을 희게
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 50, width: 100, height: 50))
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let gray = GrayImage(white.composited(over: black), maxEdge: 100)!
        XCTAssertGreaterThan(gray[50, 10], 200)
        XCTAssertLessThan(gray[50, 90], 50)
    }
}
