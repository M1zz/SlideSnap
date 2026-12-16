import Foundation

/// 받아쓰기 결과 한 토막. 시각은 녹음 시작부터의 초.
public struct TranscriptSegment: Codable, Equatable, Sendable {
    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
}
