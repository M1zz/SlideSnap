import UIKit
import os
import QuartzCore
import SlideScanning
import SlideSnapModels

/// 촬영된 사진을 감지·보정·저장까지 처리해 Slide로 만들어 주는 팩토리.
/// 백그라운드 스레드에서 호출됩니다.
enum SlideFactory {

    private static let log = Logger(subsystem: "com.leeo.slidesnap", category: "processing")

    /// - Parameter detectedQuad: 촬영 화면에서 실시간으로 잡아 둔 모서리(폴백용).
    ///   보정에 쓰는 모서리는 **촬영된 사진 자체에서** 감지합니다. 그래야 감지와 보정이
    ///   같은 좌표계라 결과 비율이 정확합니다. 실시간 모서리는 프리뷰 프레임 좌표계라
    ///   정지 사진에 그대로 적용하면 비율이 찌그러질 수 있어(예: 1:1), 감지 실패 시에만 씁니다.
    /// - Parameter createdAt: 장표 시각. 사진 앱에서 가져온 사진은 촬영 시각을 넘긴다(nil이면 지금).
    /// - Parameter enhance: 가독성 보정본까지 만들어 켜 둘지.
    /// - Parameter pinned: 사용자가 정해 둔 장표 자리다 — 다시 찾지 않고 `detectedQuad` 그대로 자른다.
    /// - Parameter focal: 찍은 렌즈의 초점 거리(→ `CameraController.focal`). 올려 · 내려 찍은 장표를 실제 비율로 편다.
    static func makeSlide(
        from image: UIImage,
        in directory: URL,
        detectedQuad: Quad? = nil,
        createdAt: Date? = nil,
        enhance: Bool = false
    ) -> Slide? {
        makeMeasuredSlide(from: image, in: directory, detectedQuad: detectedQuad, createdAt: createdAt, enhance: enhance)?.slide
    }

    /// `makeSlide` 와 같고, 펴진 장표가 사람이 읽기에 충분히 또렷한지도 함께 돌려준다(→ CaptureLegibility).
    static func makeMeasuredSlide(
        from image: UIImage,
        in directory: URL,
        detectedQuad: Quad? = nil,
        createdAt: Date? = nil,
        enhance: Bool = false,
        pinned: Bool = false,
        focal: CGFloat? = nil
    ) -> (slide: Slide, legibility: CaptureLegibility)? {
        let t0 = CACurrentMediaTime()
        let normalized = image.orientationNormalized()

        let stillQuad = pinned ? nil : ImageProcessor.detectSlideQuad(in: normalized, hint: validQuad(detectedQuad), focal: focal)
        let quad = stillQuad ?? validQuad(detectedQuad)
        let usedLiveQuad = stillQuad == nil && quad != nil
        let tDetect = CACurrentMediaTime()

        let corrected: UIImage
        if let quad, let result = ImageProcessor.perspectiveCorrected(normalized, quad: quad, focal: focal) {
            corrected = result
        } else {
            corrected = normalized
        }
        let tCorrect = CACurrentMediaTime()

        let (recognizedText, lineHeight) = ImageProcessor.recognizeTextMeasured(in: corrected)
        let legibility = CaptureLegibility(
            slideWidth: corrected.size.width * corrected.scale,
            lineHeight: lineHeight
        )

        let id = UUID()
        var slide = Slide(
            id: id,
            createdAt: createdAt ?? Date(),
            originalFile: "\(id.uuidString)-orig.jpg",
            correctedFile: "\(id.uuidString)-corr.jpg",
            thumbFile: "\(id.uuidString)-thumb.jpg",
            corners: quad,
            autoDetected: quad != nil,
            recognizedText: recognizedText,
            focal: focal.map(Double.init)
        )

        guard
            write(normalized, quality: 0.85, to: directory.appendingPathComponent(slide.originalFile)),
            write(corrected, quality: 0.9, to: directory.appendingPathComponent(slide.correctedFile))
        else { return nil }

        // 가독성 보정을 요청했으면 보정본을 만들고 썸네일도 보정본 기준으로 쓴다(실패하면 보정 없이).
        var thumbSource = corrected
        if enhance, let enhanced = ImageProcessor.enhanceReadability(corrected) {
            let enhancedName = "\(id.uuidString)-enh.jpg"
            if write(enhanced, quality: 0.9, to: directory.appendingPathComponent(enhancedName)) {
                slide.enhanced = true
                slide.enhancedFile = enhancedName
                thumbSource = enhanced
            }
        }
        guard write(thumbSource.downsampled(maxDimension: 600), quality: 0.7, to: directory.appendingPathComponent(slide.thumbFile)) else {
            return nil
        }

        let tEnd = CACurrentMediaTime()
        log.info("makeSlide total \(tEnd - t0, format: .fixed(precision: 2))s (detect \(tDetect - t0, format: .fixed(precision: 2))s live=\(usedLiveQuad), correct \(tCorrect - tDetect, format: .fixed(precision: 2))s, write \(tEnd - tCorrect, format: .fixed(precision: 2))s) width \(Int(legibility.slideWidth)) line \(Int(legibility.lineHeight ?? 0))")
        return (slide, legibility)
    }

    /// 모서리를 새로 지정해 보정본을 다시 만듭니다. quad가 nil이면 원본 그대로 사용합니다.
    static func reprocess(slide: Slide, quad: Quad?, in directory: URL) -> Slide? {
        let originalURL = directory.appendingPathComponent(slide.originalFile)
        guard let stored = UIImage(contentsOfFile: originalURL.path) else { return nil }
        // 원본 파일은 찍힌 그대로다. 사용자가 돌려 둔 만큼 돌려 세운 뒤에 편다.
        let original = stored.turned(quarterTurns: slide.quarterTurns).orientationNormalized()

        var updated = slide
        let corrected: UIImage
        if let quad, let result = ImageProcessor.perspectiveCorrected(original, quad: quad, focal: slide.focal.map { CGFloat($0) }) {
            corrected = result
            updated.corners = quad
        } else {
            corrected = original
            updated.corners = nil
        }
        updated.autoDetected = false
        updated.recognizedText = ImageProcessor.recognizeText(in: corrected)

        guard write(corrected, quality: 0.9, to: directory.appendingPathComponent(updated.correctedFile)) else {
            return nil
        }

        // 가독성 보정이 켜져 있던 장표는 새 보정본을 기준으로 보정본·썸네일을 다시 만든다.
        if slide.enhanced == true, let enhanced = ImageProcessor.enhanceReadability(corrected) {
            let enhancedName = updated.enhancedFile ?? "\(updated.id.uuidString)-enh.jpg"
            guard
                write(enhanced, quality: 0.9, to: directory.appendingPathComponent(enhancedName)),
                write(enhanced.downsampled(maxDimension: 600), quality: 0.7, to: directory.appendingPathComponent(updated.thumbFile))
            else { return nil }
            updated.enhanced = true
            updated.enhancedFile = enhancedName
        } else {
            guard write(corrected.downsampled(maxDimension: 600), quality: 0.7, to: directory.appendingPathComponent(updated.thumbFile)) else {
                return nil
            }
        }

        return updated
    }

    /// 장표를 시계 방향으로 90° 돌립니다. 원본 파일은 건드리지 않고 돌린 횟수만 적은 뒤,
    /// 모서리도 같이 돌려 보정본 · 가독성 보정본 · 썸네일 · 인식한 글자를 다시 만듭니다.
    static func rotate(slide: Slide, in directory: URL) -> Slide? {
        var turned = slide
        turned.rotation = (slide.quarterTurns + 1) % 4
        guard var updated = reprocess(slide: turned, quad: slide.corners?.rotatedClockwise(), in: directory) else { return nil }
        // 돌리기는 모서리를 손으로 고친 것이 아니다.
        updated.autoDetected = slide.autoDetected
        return updated
    }

    /// 가독성 보정을 켜거나 끕니다.
    /// - 켜면: 원근 보정본에서 보정본(enhancedFile)을 만들어 저장하고, 썸네일도 보정본 기준으로 갱신합니다.
    /// - 끄면: 썸네일을 원근 보정본 기준으로 되돌립니다(보정본 파일은 남겨 빠른 재적용에 씁니다).
    static func setEnhancement(_ enabled: Bool, slide: Slide, in directory: URL) -> Slide? {
        let correctedURL = directory.appendingPathComponent(slide.correctedFile)
        guard let corrected = UIImage(contentsOfFile: correctedURL.path) else { return nil }

        var updated = slide
        if enabled {
            guard let enhanced = ImageProcessor.enhanceReadability(corrected) else { return nil }
            let enhancedName = slide.enhancedFile ?? "\(slide.id.uuidString)-enh.jpg"
            guard
                write(enhanced, quality: 0.9, to: directory.appendingPathComponent(enhancedName)),
                write(enhanced.downsampled(maxDimension: 600), quality: 0.7, to: directory.appendingPathComponent(slide.thumbFile))
            else { return nil }
            updated.enhanced = true
            updated.enhancedFile = enhancedName
        } else {
            guard write(corrected.downsampled(maxDimension: 600), quality: 0.7, to: directory.appendingPathComponent(slide.thumbFile)) else {
                return nil
            }
            updated.enhanced = false
        }
        return updated
    }

    /// 실시간 모서리가 보정에 쓸 만한지 검사합니다.
    /// nil이거나, 좌표가 범위를 벗어나거나, 감싸는 면적이 너무 작으면(≈찌그러짐) 무시합니다.
    private static func validQuad(_ quad: Quad?) -> Quad? {
        guard let quad else { return nil }
        let points = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
        for p in points where p.x < -0.05 || p.x > 1.05 || p.y < -0.05 || p.y > 1.05 {
            return nil
        }
        // 신발끈 공식으로 다각형 면적 계산 (정규화 좌표 기준)
        var area: CGFloat = 0
        for i in 0..<points.count {
            let a = points[i], b = points[(i + 1) % points.count]
            area += a.x * b.y - b.x * a.y
        }
        area = abs(area) / 2
        // 멀리서 찍은 화면은 사진의 몇 %만 차지한다(뒷자리에서 TV 는 0.05 아래로도 내려간다).
        return area >= 0.02 ? quad : nil
    }

    private static func write(_ image: UIImage, quality: CGFloat, to url: URL) -> Bool {
        guard let data = image.jpegData(compressionQuality: quality) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
