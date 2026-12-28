#if canImport(UIKit)
import UIKit
import Vision
import CoreImage
import os
import QuartzCore

/// Vision 사각형 감지 + Core Image 원근 보정
public enum ImageProcessor {

    private static let ciContext = CIContext()

    /// 사진에서 장표 화면을 자동 감지합니다(→ ScreenDetector).
    /// 반환되는 Quad는 왼쪽 위 원점, 0...1 정규화 좌표입니다.
    /// - Parameter hint: 촬영 화면에서 잡아 두었던 모서리. 있으면 같은 화면을 고른다(사용자가 초록으로 본 그 네모).
    /// - Parameter focal: 찍은 렌즈의 초점 거리(→ `CameraController.focal`). 모르면 아이폰 기본 렌즈 값.
    public static func detectSlideQuad(in image: UIImage, hint: Quad? = nil, focal: CGFloat? = nil) -> Quad? {
        // 12MP 원본에 감지를 돌리면 매우 느리므로 긴 변 1024px로 줄여서 감지합니다.
        // 정규화 좌표(0...1)라 축소해도 결과 좌표는 그대로입니다.
        let working = image.downsampled(maxDimension: 1024)
        guard let cgImage = working.cgImage else { return nil }
        return ScreenDetector.detect(in: CIImage(cgImage: cgImage), previous: hint, focal: focal ?? Quad.defaultFocal)
    }

    /// 글자 인식에 쓸 언어 — 기기에 설정한 언어(우선순위 순)를 먼저, 그다음 영어·한국어.
    /// 한국어·영어만 두면 일본어·중국어·러시아어·태국어 장표는 글자를 못 읽어 검색이 안 된다.
    /// Vision 이 지원하지 않는 언어(예: 그리스어)는 건너뛴다.
    public static let ocrLanguages: [String] = {
        var result: [String] = []
        for code in Locale.preferredLanguages + ["en-US", "ko-KR"] {
            if let match = recognitionLanguage(for: code), !result.contains(match) { result.append(match) }
        }
        return result
    }()

    /// 사용자의 첫 언어를 읽을 수 있는가. 못 읽는 언어의 장표는 인식 텍스트가 엉뚱한 글자로 나온다.
    public static let readsPrimaryLanguage = Locale.preferredLanguages.first.map { recognitionLanguage(for: $0) != nil } ?? true

    /// 언어 코드에 맞는 Vision 인식 언어. 지원하지 않으면 nil.
    public static func recognitionLanguage(for code: String) -> String? {
        let supported = supportedLanguages
        let lower = code.lowercased()
        let base = String(lower.split(separator: "-").first ?? "")
        if base == "zh" {
            // 번체: zh-Hant · zh-TW · zh-HK · zh-MO, 그 밖은 간체
            let hant = lower.contains("hant") || lower.hasSuffix("-tw") || lower.hasSuffix("-hk") || lower.hasSuffix("-mo")
            return supported.first { $0 == (hant ? "zh-Hant" : "zh-Hans") }
        }
        if base == "no" || base == "nb" {
            return supported.first { $0.lowercased().hasPrefix("nb") } ?? supported.first { $0.lowercased().hasPrefix("no") }
        }
        return supported.first { $0.lowercased() == lower }
            ?? supported.first { $0.lowercased().split(separator: "-").first.map(String.init) == base }
    }

    private static let supportedLanguages: [String] = {
        let probe = VNRecognizeTextRequest()
        probe.recognitionLevel = .accurate
        return (try? probe.supportedRecognitionLanguages()) ?? ["en-US", "ko-KR"]
    }()

    /// 장표 이미지에서 텍스트를 인식합니다(온디바이스 Vision, 기기 언어 + 영어·한국어).
    /// 인식된 줄들을 개행으로 이어 반환하며, 글자가 없으면 빈 문자열을 반환합니다.
    public static func recognizeText(in image: UIImage) -> String {
        recognizeTextMeasured(in: image).text
    }

    /// 글자 인식과 함께, 읽힌 글줄 높이의 중간값(원본 픽셀)을 돌려준다 — 글자가 너무 작게 찍혔는지 보는 데 쓴다.
    public static func recognizeTextMeasured(in image: UIImage) -> (text: String, lineHeight: CGFloat?) {
        // 정확도를 위해 너무 작지 않게, 대신 과도한 해상도는 줄여서 인식합니다.
        guard let cgImage = image.downsampled(maxDimension: 2000).cgImage else { return ("", nil) }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ocrLanguages

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ("", nil)
        }

        let results = request.results ?? []
        let lines = results.compactMap { $0.topCandidates(1).first?.string }
        // 상자 높이는 정규화 값이라, 줄이기 전 그림의 픽셀 높이를 곱하면 찍힌 그대로의 글줄 높이가 된다.
        let pixelHeight = image.size.height * image.scale
        let heights = results.map { $0.boundingBox.height * pixelHeight }.sorted()
        let median = heights.isEmpty ? nil : heights[heights.count / 2]
        return (lines.joined(separator: "\n"), median)
    }

    /// 강의 장표를 다시 보기 좋게 가독성을 보정합니다.
    /// 그림자를 밝히고 대비·채도를 살짝 올려 글씨가 또렷해지도록 합니다(스캔 느낌).
    public static func enhanceReadability(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        var ci = CIImage(cgImage: cgImage)

        // 1) 그림자/반사로 어두워진 부분을 밝혀 배경을 고르게.
        if let f = CIFilter(name: "CIHighlightShadowAdjust") {
            f.setValue(ci, forKey: kCIInputImageKey)
            f.setValue(0.9, forKey: "inputShadowAmount")
            f.setValue(1.0, forKey: "inputHighlightAmount")
            if let out = f.outputImage { ci = out }
        }
        // 2) 대비·밝기·채도를 살짝 끌어올려 글씨를 또렷하게.
        if let f = CIFilter(name: "CIColorControls") {
            f.setValue(ci, forKey: kCIInputImageKey)
            f.setValue(1.12, forKey: kCIInputContrastKey)
            f.setValue(0.03, forKey: kCIInputBrightnessKey)
            f.setValue(1.08, forKey: kCIInputSaturationKey)
            if let out = f.outputImage { ci = out }
        }

        guard let outCG = ciContext.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: outCG)
    }

    /// 주어진 모서리를 기준으로 원근 보정을 적용해 반듯한 직사각형 이미지를 만듭니다.
    /// 올려 찍거나 내려 찍어 눌려 보이는 장표도 실제 비율로 편다(→ `Quad.trueAspect`).
    /// - Parameter focal: 찍은 렌즈의 초점 거리(사진 긴 변 = 1). 모르면 아이폰 기본 렌즈 값.
    public static func perspectiveCorrected(_ image: UIImage, quad: Quad, focal: CGFloat? = nil) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let ciImage = CIImage(cgImage: cgImage)
        let width = ciImage.extent.width
        let height = ciImage.extent.height

        // 정규화(왼쪽 위 원점) → CI 픽셀 좌표(왼쪽 아래 원점)
        func ciVector(_ p: CGPoint) -> CIVector {
            CIVector(x: p.x * width, y: (1 - p.y) * height)
        }

        let output = ciImage.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": ciVector(quad.topLeft),
            "inputTopRight": ciVector(quad.topRight),
            "inputBottomRight": ciVector(quad.bottomRight),
            "inputBottomLeft": ciVector(quad.bottomLeft)
        ])

        let flat = stretched(output, to: quad.trueAspect(imageSize: ciImage.extent.size, focal: focal ?? Quad.defaultFocal))
        guard let outputCG = ciContext.createCGImage(flat, from: flat.extent.integral) else { return nil }
        return UIImage(cgImage: outputCG)
    }

    /// 편 그림을 실제 비율로 늘인다. 줄이지 않고 짧은 쪽만 늘여 글씨의 픽셀을 잃지 않는다.
    private static func stretched(_ image: CIImage, to aspect: CGFloat?) -> CIImage {
        let size = image.extent.size
        guard let aspect, size.width > 0, size.height > 0 else { return image }
        let target = Quad.snappedAspect(aspect)
        let current = size.width / size.height
        guard abs(target / current - 1) > 0.01 else { return image }
        let transform = target > current
            ? CGAffineTransform(scaleX: target / current, y: 1)
            : CGAffineTransform(scaleX: 1, y: current / target)
        let moved = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        return moved.transformed(by: transform, highQualityDownsample: true)
    }
}

extension UIImage {
    /// 시계 방향으로 90° 씩 돌린 그림. 픽셀은 그대로 두고 방향만 적으므로 가볍다(화면에 띄울 때는 이것으로 충분하다).
    /// 픽셀까지 돌려야 하면 뒤에 `orientationNormalized()` 를 붙인다.
    public func turned(quarterTurns: Int) -> UIImage {
        guard let cgImage, imageOrientation == .up else { return self }
        let orientation: UIImage.Orientation
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: orientation = .right
        case 2: orientation = .down
        case 3: orientation = .left
        default: return self
        }
        return UIImage(cgImage: cgImage, scale: scale, orientation: orientation)
    }

    /// EXIF 회전 정보를 실제 픽셀에 반영해 orientation이 .up인 이미지로 만듭니다.
    public func orientationNormalized() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat.default()
        // 넓은 색 화면에서는 기본값이 16비트 버퍼라 12MP 사진이면 매우 무겁다. 사진·장표는 8비트로 충분하다.
        format.preferredRange = .standard
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// 라플라시안 분산으로 선명도를 추정합니다. 값이 낮을수록 흐릿(흔들림/초점 나감)합니다.
    /// 계산할 수 없으면 nil을 반환합니다. 속도를 위해 256px 그레이스케일로 계산합니다.
    public func sharpnessVariance() -> Double? {
        guard let cg = downsampled(maxDimension: 256).cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w >= 3, h >= 3 else { return nil }

        var gray = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        // 4-이웃 라플라시안의 분산(에지 강도의 분산). 흐린 이미지는 에지가 약해 분산이 낮습니다.
        var sum = 0.0, sumSq = 0.0
        var n = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let lap = 4.0 * Double(gray[i])
                    - Double(gray[i - 1]) - Double(gray[i + 1])
                    - Double(gray[i - w]) - Double(gray[i + w])
                sum += lap
                sumSq += lap * lap
                n += 1
            }
        }
        guard n > 0 else { return nil }
        let mean = sum / Double(n)
        return max(0, sumSq / Double(n) - mean * mean)
    }

    /// 흔들리거나 초점이 나가 흐릿한지 여부. 선명도가 threshold 미만이면 흐릿하다고 봅니다.
    /// 계산할 수 없으면(안전) false를 반환해 걸러내지 않습니다.
    /// - Note: threshold는 콘텐츠·기기에 따라 달라 실기기 튜닝이 필요합니다(기본값은 보수적).
    public func isBlurry(threshold: Double = 90) -> Bool {
        guard let variance = sharpnessVariance() else { return false }
        return variance < threshold
    }

    /// 긴 변이 maxDimension을 넘지 않도록 축소한 이미지를 반환합니다.
    public func downsampled(maxDimension: CGFloat) -> UIImage {
        let largest = max(size.width, size.height)
        guard largest > maxDimension, largest > 0 else { return self }
        let ratio = maxDimension / largest
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat.default()
        // 넓은 색 화면에서는 기본값이 16비트 버퍼라 12MP 사진이면 매우 무겁다. 사진·장표는 8비트로 충분하다.
        format.preferredRange = .standard
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

#endif
