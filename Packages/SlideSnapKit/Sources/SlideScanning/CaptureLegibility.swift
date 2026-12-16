import CoreGraphics

/// 찍힌 장표를 사람이 읽기에 충분한지. 무음 촬영(동영상 화면 한 장)은 사진보다 거칠어서,
/// 멀리 있는 화면을 찍으면 글자가 몇 픽셀 높이로 뭉개진다 — 그때 '소리가 나도 선명하게' 를 권한다.
public struct CaptureLegibility: Equatable {
    public init(slideWidth: CGFloat, lineHeight: CGFloat? = nil) {
        self.slideWidth = slideWidth
        self.lineHeight = lineHeight
    }

    /// 펴진 장표의 가로 픽셀
    public let slideWidth: CGFloat
    /// 읽힌 글줄 높이의 중간값(픽셀). 글자를 못 읽었으면 nil.
    public let lineHeight: CGFloat?

    /// 글줄이 이보다 낮으면 확대해 읽기 힘들다(본문 한 줄이 ~20px 아래로 내려가면 받침 · 획이 뭉개진다).
    public static let minLineHeight: CGFloat = 22
    /// 글자를 하나도 못 읽었는데 장표 폭까지 이보다 좁으면 너무 작게 찍힌 것이다.
    public static let minWidthWithoutText: CGFloat = 1200

    public var isHardToRead: Bool {
        if let lineHeight { return lineHeight < Self.minLineHeight }
        return slideWidth < Self.minWidthWithoutText
    }
}
