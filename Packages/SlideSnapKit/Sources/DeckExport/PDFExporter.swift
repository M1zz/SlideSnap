#if canImport(UIKit)
import UIKit
import ImageIO

/// PDF 페이지당 장표 배치 방식.
public enum PDFLayout: Identifiable {
    case one    // 한 장씩 (원본 비율 유지, 크게 보기)
    case two    // 두 장씩 (복습용)
    case four   // 네 장씩 (요약/손필기용)

    public var id: Int { perPage }
    public var perPage: Int {
        switch self {
        case .one: return 1
        case .two: return 2
        case .four: return 4
        }
    }

    public var label: String {
        switch self {
        case .one: return String(localized: "한 장씩 (크게 보기)")
        case .two: return String(localized: "두 장씩 (복습용)")
        case .four: return String(localized: "네 장씩 (요약용)")
        }
    }
}

/// 발표의 보정된 장표들을 순서대로 묶어 복습용 PDF로 만듭니다.
/// 각 장표에는 번호가 붙고, 여러 장 레이아웃은 A4 세로 페이지에 격자로 배치됩니다.
/// 메모가 있는 장표는 그 아래에 메모를 함께 적습니다.
public enum PDFExporter {

    public struct Page: Sendable {
        public init(imageURL: URL, memo: String? = nil) {
            self.imageURL = imageURL
            self.memo = memo
        }

        public let imageURL: URL
        public let memo: String?
    }

    /// 페이지 폭 기준 (A4 가로 폭 포인트) — 한 장씩 레이아웃에서 사용
    private static let pageWidth: CGFloat = 842
    /// A4 세로 페이지 (포인트, 72dpi) — 여러 장 레이아웃에서 사용
    private static let a4Portrait = CGSize(width: 595, height: 842)
    /// PDF에 넣기 전 이미지 축소 상한 (픽셀)
    private static let maxImageDimension: CGFloat = 2200

    public static func makePDF(title: String, pages: [Page], layout: PDFLayout = .one) -> URL? {
        guard !pages.isEmpty else { return nil }

        let fileName = sanitizeFileName(title) + ".pdf"
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        // 렌더러 bounds는 첫 페이지 기본값일 뿐, 실제 페이지는 beginPage로 지정합니다.
        let renderer = UIGraphicsPDFRenderer(
            bounds: CGRect(origin: .zero, size: a4Portrait), format: format
        )

        do {
            try renderer.writePDF(to: outputURL) { context in
                if layout == .one {
                    drawOnePerPage(context: context, title: title, pages: pages)
                } else {
                    drawGrid(context: context, title: title, pages: pages, perPage: layout.perPage)
                }
            }
            return outputURL
        } catch {
            return nil
        }
    }

    /// 장표 그림을 긴 변 `maxImageDimension` 이하로 읽는다. 원본(12MP)을 다 펼친 뒤 줄이지 않고
    /// 처음부터 작게 풀어서, 장표가 많아도 메모리 · 시간이 덜 든다.
    private static func loadImage(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxImageDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    // MARK: - 한 장씩 (원본 비율, 크게)

    private static func drawOnePerPage(context: UIGraphicsPDFRendererContext, title: String, pages: [Page]) {
        var wroteAnyPage = false
        for (index, page) in pages.enumerated() {
            autoreleasepool {
                guard let image = loadImage(page.imageURL) else { return }
                let imageSize = onePageSize(for: image)
                let imageRect = CGRect(origin: .zero, size: imageSize)
                // 메모가 있으면 장표 아래로 페이지를 늘려 적는다.
                let memoPadding: CGFloat = 24
                let memoWidth = imageSize.width - memoPadding * 2
                let memoHeight = page.memo.map { ceil(memoTextHeight($0, width: memoWidth, fontSize: 14)) + memoPadding * 2 } ?? 0
                let pageRect = CGRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height + memoHeight)
                context.beginPage(withBounds: pageRect, pageInfo: [:])
                image.draw(in: imageRect)
                drawBadge("\(index + 1)", in: imageRect)
                if let memo = page.memo {
                    drawMemo(memo, in: CGRect(x: memoPadding, y: imageSize.height + memoPadding,
                                              width: memoWidth, height: memoHeight - memoPadding * 2), fontSize: 14)
                }
                wroteAnyPage = true
            }
        }
        if !wroteAnyPage { context.beginPage() }
    }

    private static func onePageSize(for image: UIImage) -> CGSize {
        guard image.size.width > 0 else { return CGSize(width: pageWidth, height: pageWidth * 9 / 16) }
        let scale = pageWidth / image.size.width
        return CGSize(width: pageWidth, height: max(1, image.size.height * scale))
    }

    // MARK: - 여러 장 격자 (복습/요약용)

    private static func drawGrid(context: UIGraphicsPDFRendererContext, title: String, pages: [Page], perPage: Int) {
        let page = a4Portrait
        let margin: CGFloat = 28
        let headerHeight: CGFloat = 30
        let gutter: CGFloat = 16
        let numberHeight: CGFloat = 14
        // 메모가 하나라도 있으면 모든 칸에 같은 높이의 메모 자리를 두어 격자를 고르게 한다.
        let memoFontSize: CGFloat = 9
        let memoHeight: CGFloat = pages.contains { $0.memo != nil } ? 40 : 0

        // 열/행 구성: 2장 → 1열 2행, 4장 → 2열 2행
        let columns = perPage == 2 ? 1 : 2
        let rows = 2

        let contentTop = margin + headerHeight
        let contentWidth = page.width - margin * 2
        let contentHeight = page.height - contentTop - margin
        let cellWidth = (contentWidth - gutter * CGFloat(columns - 1)) / CGFloat(columns)
        let cellHeight = (contentHeight - gutter * CGFloat(rows - 1)) / CGFloat(rows)

        let totalPages = Int(ceil(Double(pages.count) / Double(perPage)))

        for pageIndex in 0..<max(totalPages, 1) {
            context.beginPage(withBounds: CGRect(origin: .zero, size: page), pageInfo: [:])
            drawHeader(title: title, page: pageIndex + 1, of: totalPages, in: page, margin: margin)

            for slot in 0..<perPage {
                let slideIndex = pageIndex * perPage + slot
                guard slideIndex < pages.count else { break }

                let col = slot % columns
                let row = slot / columns
                let cellX = margin + CGFloat(col) * (cellWidth + gutter)
                let cellY = contentTop + CGFloat(row) * (cellHeight + gutter)
                let imageArea = CGRect(x: cellX, y: cellY, width: cellWidth, height: cellHeight - numberHeight - memoHeight)

                autoreleasepool {
                    guard let image = loadImage(pages[slideIndex].imageURL) else { return }
                    let rect = aspectFitRect(imageSize: image.size, in: imageArea)
                    image.draw(in: rect)
                    // 이미지 아래 가운데에 장표 번호
                    drawNumberLabel(
                        "\(slideIndex + 1)",
                        centerX: imageArea.midX,
                        y: imageArea.maxY + 1,
                        width: cellWidth
                    )
                    if let memo = pages[slideIndex].memo {
                        drawMemo(memo, in: CGRect(x: cellX, y: imageArea.maxY + numberHeight + 2,
                                                  width: cellWidth, height: memoHeight - 2), fontSize: memoFontSize)
                    }
                }
            }
        }
    }

    private static func drawHeader(title: String, page: Int, of total: Int, in pageSize: CGSize, margin: CGFloat) {
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 13),
            .foregroundColor: UIColor.black
        ]
        let pageAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11),
            .foregroundColor: UIColor.gray
        ]
        let titleString = title as NSString
        titleString.draw(at: CGPoint(x: margin, y: margin), withAttributes: titleAttrs)

        let pageText = "\(page) / \(max(total, 1))" as NSString
        let size = pageText.size(withAttributes: pageAttrs)
        pageText.draw(at: CGPoint(x: pageSize.width - margin - size.width, y: margin + 1), withAttributes: pageAttrs)

        // 헤더 아래 구분선
        let line = UIBezierPath()
        line.move(to: CGPoint(x: margin, y: margin + 22))
        line.addLine(to: CGPoint(x: pageSize.width - margin, y: margin + 22))
        UIColor(white: 0.85, alpha: 1).setStroke()
        line.lineWidth = 0.5
        line.stroke()
    }

    private static func drawNumberLabel(_ text: String, centerX: CGFloat, y: CGFloat, width: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: UIColor.darkGray
        ]
        let string = text as NSString
        let size = string.size(withAttributes: attrs)
        string.draw(at: CGPoint(x: centerX - size.width / 2, y: y), withAttributes: attrs)
    }

    private static func memoAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: UIColor.darkGray]
    }

    private static func memoTextHeight(_ memo: String, width: CGFloat, fontSize: CGFloat) -> CGFloat {
        (memo as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin,
            attributes: memoAttributes(fontSize: fontSize),
            context: nil
        ).height
    }

    /// 메모를 영역 안에 적는다. 넘치면 마지막 줄을 말줄임으로 자른다.
    private static func drawMemo(_ memo: String, in rect: CGRect, fontSize: CGFloat) {
        (memo as NSString).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: memoAttributes(fontSize: fontSize),
            context: nil
        )
    }

    /// 한 장씩 레이아웃에서 페이지 모서리에 붙는 번호 배지.
    private static func drawBadge(_ text: String, in pageRect: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 15),
            .foregroundColor: UIColor.white
        ]
        let string = text as NSString
        let textSize = string.size(withAttributes: attrs)
        let padding: CGFloat = 7
        let badgeSize = CGSize(width: max(textSize.width + padding * 2, 26), height: textSize.height + padding)
        let badgeRect = CGRect(
            x: pageRect.maxX - badgeSize.width - 14,
            y: pageRect.maxY - badgeSize.height - 14,
            width: badgeSize.width,
            height: badgeSize.height
        )
        let bg = UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeSize.height / 2)
        UIColor(white: 0, alpha: 0.55).setFill()
        bg.fill()
        string.draw(
            at: CGPoint(x: badgeRect.midX - textSize.width / 2, y: badgeRect.midY - textSize.height / 2),
            withAttributes: attrs
        )
    }

    /// 이미지를 영역 안에 비율 유지로 가운데 정렬해 넣을 사각형을 계산합니다.
    private static func aspectFitRect(imageSize: CGSize, in area: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, area.width > 0, area.height > 0 else { return area }
        let scale = min(area.width / imageSize.width, area.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    private static func sanitizeFileName(_ name: String) -> String {
        ExportFileName.base(name)
    }
}

/// 내보낼 파일 이름(확장자 앞부분)을 발표 제목에서 만든다.
public enum ExportFileName {
    /// 파일 이름은 255바이트까지다. 번호 · 확장자(" 0001.jpeg" 등)를 붙일 자리를 남겨 두고,
    /// 한글이 풀어 쓰여(NFD) 길어지는 파일 시스템도 있어서 풀어 쓴 길이로 잰다.
    public static let maxBytes = 200

    public static func base(_ title: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = title
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespaces)
        var result = ""
        var bytes = 0
        for character in cleaned {
            let size = String(character).decomposedStringWithCanonicalMapping.utf8.count
            if bytes + size > maxBytes { break }
            result.append(character)
            bytes += size
        }
        // 마침표로 시작하면 숨김 파일이 된다.
        while result.hasPrefix(".") { result.removeFirst() }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "slides" : result
    }
}
#endif
