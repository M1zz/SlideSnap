import CoreGraphics
import CoreImage

/// 8비트 회색 그림. 감지 · 선명도 계산이 픽셀을 직접 읽을 때 쓴다(플랫폼 그림 형식에 묶이지 않게).
public struct GrayImage {
    public let width: Int
    public let height: Int
    /// 위 줄부터, 한 줄에 `width` 바이트.
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// CIImage 를 긴 변 `maxEdge` 이하로 줄여 회색으로 떠 온다.
    public init?(_ image: CIImage, maxEdge: CGFloat, context: CIContext = GrayImage.context) {
        let extent = image.extent
        guard extent.width >= 3, extent.height >= 3, extent.width.isFinite, extent.height.isFinite else { return nil }
        let scale = min(1, maxEdge / max(extent.width, extent.height))
        let w = Int((extent.width * scale).rounded()), h = Int((extent.height * scale).rounded())
        guard w >= 3, h >= 3 else { return nil }
        let scaled = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(w) / extent.width, y: CGFloat(h) / extent.height))
        var pixels = [UInt8](repeating: 0, count: w * h)
        context.render(scaled, toBitmap: &pixels, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                       format: .L8, colorSpace: nil)
        self.init(width: w, height: h, pixels: pixels)
    }

    public static let context = CIContext(options: [.cacheIntermediates: false])

    @inline(__always) public subscript(x: Int, y: Int) -> UInt8 { pixels[y * width + x] }
}
