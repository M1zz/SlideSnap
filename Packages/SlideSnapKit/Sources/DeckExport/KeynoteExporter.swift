//
//  KeynoteExporter.swift
//  SlideSnap
//
//  장표 사진들을 Keynote(.key) 파일로 내보낸다. 장표마다 16:9 슬라이드 1장(검은 바탕),
//  사진은 비율을 유지해 가운데 맞춤하고, 메모는 발표자 노트로 넣는다.
//
//  .key 는 애플이 공개하지 않은 형식이라 처음부터 짓지 않는다. Keynote 로 만든 한 장짜리 발표
//  (KeynoteTemplate.plist — scripts/make_keynote_template.py 가 만든다)를 틀로 삼아,
//  그 장표를 장표 수만큼 복제하고 그림 · 노트 · 목록만 바꿔 넣는다.
//
//  파일 구조: ZIP 안에 Index/*.iwa(Snappy 로 누른 protobuf 객체 묶음) · Data/(그림) · Metadata/.
//    · Index/Slide-<id>.iwa  장표 하나(장표 · 그림 · 발표자 노트 객체)
//    · Index/Document.iwa    발표. 장표 목록은 장표마다 하나씩 있는 '장표 노드'로 잇는다
//    · Index/Metadata.iwa    묶음 목록 — 어떤 .iwa 가 있고, 어떤 그림 파일이 있는지
//  객체는 번호(id)로 서로를 가리키므로, 복제한 장표에는 새 번호를 주고 가리키는 곳을 모두 고친다.
//  첫 장표는 틀의 번호를 그대로 쓴다(화면 상태 파일이 그 장표를 가리키고 있어서).
//
//  Foundation + ImageIO + CryptoKit 만 사용한다(UIKit 없이 macOS 에서도 컴파일된다).
//  ⚠️ 틀을 바꾸면 만든 파일을 꼭 Keynote 에서 열어 볼 것 — 형식이 조금만 어긋나도 열리지 않는다.
//

import CryptoKit
import Foundation
import ImageIO

public enum KeynoteExporter {
    /// 슬라이드 한 장의 입력. 이미지는 JPEG 또는 PNG 파일.
    public struct SlideInput {
        public init(imageURL: URL, notes: String? = nil) {
            self.imageURL = imageURL
            self.notes = notes
        }

        public let imageURL: URL
        public let notes: String?
    }

    public enum ExportError: LocalizedError {
        /// JPEG·PNG 가 아니거나 크기를 읽을 수 없는 이미지.
        case unsupportedImage(URL)
        /// 앱에 든 틀을 읽지 못했다(앱이 깨졌을 때만).
        case templateUnreadable

        public var errorDescription: String? {
            switch self {
            case .unsupportedImage(let url): return String(localized: "지원하지 않는 이미지입니다: \(url.lastPathComponent)")
            case .templateUnreadable: return String(localized: "Keynote 파일을 만들지 못했어요.")
            }
        }
    }

    /// 틀의 슬라이드 크기(pt).
    private static let slideWidth = 1920.0
    private static let slideHeight = 1080.0

    // MARK: - 공개 API

    /// slides 를 슬라이드로 담은 .key 를 outputURL 에 쓴다.
    /// - Parameter templateURL: 틀 파일. nil 이면 앱 번들의 KeynoteTemplate.plist.
    public static func makeKeynote(slides: [SlideInput], outputURL: URL, templateURL: URL? = nil) throws {
        let template = try Template(url: templateURL)
        var zip = ZipWriter()

        let prototype = try Archive.parseAll(template.slide)
        let prototypeIDs = prototype.map(\.id)
        var documentArchives = try Archive.parseAll(template.document)
        var metadataArchives = try Archive.parseAll(template.metadata)
        guard !slides.isEmpty,
              let nodeIndex = documentArchives.firstIndex(where: { $0.id == template.nodeID }),
              let showIndex = documentArchives.firstIndex(where: { $0.id == template.showID }),
              !metadataArchives.isEmpty, metadataArchives[0].payloads.count == 1,
              var package = PB.parse(metadataArchives[0].payloads[0]),
              let lastObjectID = package.first(where: { $0.number == 1 })?.varint,
              let slideComponent = package.first(where: { $0.number == 3 && $0.id == template.slideID }),
              let imageDataInfo = package.first(where: { $0.number == 4 && $0.id == template.imageDataID })
        else { throw ExportError.templateUnreadable }

        var nextObjectID = lastObjectID + 1
        var nextDataID = (package.filter { $0.number == 4 }.compactMap(\.id).max() ?? 0) + 1

        var nodes: [Archive] = []
        var slideComponents: [PB.Field] = []
        var dataInfos: [PB.Field] = []
        var nodeUUIDEntries: [PB.Field] = []
        var firstImage: Data?
        /// 그림 내용(SHA-1) → 그림 번호. 같은 그림이 두 번 나오면 파일 하나를 같이 쓴다 —
        /// 내용이 같은 그림 항목이 둘이면 Keynote 가 열다가 죽는다.
        var dataIDs: [[UInt8]: UInt64] = [:]

        for (index, input) in slides.enumerated() {
            let data = try Data(contentsOf: input.imageURL)
            guard let ext = PPTXExporter.imageExtension(of: data),
                  let size = PPTXExporter.displayPixelSize(of: data) else {
                throw ExportError.unsupportedImage(input.imageURL)
            }
            if index == 0 { firstImage = data }

            // 번호 바꿈표: 첫 장표는 틀 번호 그대로, 나머지는 새 번호.
            var map: [UInt64: UInt64] = [:]
            var nodeID = template.nodeID
            if index > 0 {
                for id in prototypeIDs {
                    map[id] = nextObjectID
                    nextObjectID += 1
                }
                nodeID = nextObjectID
                nextObjectID += 1
            }
            let digest = Array(Insecure.SHA1.hash(data: data))
            let knownDataID = dataIDs[digest]
            let dataID = knownDataID ?? nextDataID
            if knownDataID == nil {
                dataIDs[digest] = dataID
                nextDataID += 1
            }
            map[template.imageDataID] = dataID
            let slideID = map[template.slideID] ?? template.slideID
            let imageID = map[template.imageID] ?? template.imageID

            // 장표 묶음
            let archives = prototype.map { original -> Archive in
                var archive = original.remapped(map, droppingData: template.thumbDataID)
                if original.id == template.imageID {
                    archive.payloads[0] = imagePayload(archive.payloads[0], pixelSize: size)
                } else if original.id == template.noteStorageID {
                    archive.payloads[0] = notePayload(archive.payloads[0], text: input.notes)
                }
                return archive
            }
            zip.addFile(path: "Index/Slide-\(slideID).iwa", data: Data(IWA.compress(Archive.serialize(archives))))

            // 그림 파일
            if knownDataID == nil {
                let fileExtension = ext == "jpeg" ? "jpg" : ext
                let preferredName = String(format: "slide-%03ld.%@", index + 1, fileExtension)
                let fileName = String(format: "slide-%03ld-%llu.%@", index + 1, dataID, fileExtension)
                zip.addFile(path: "Data/" + fileName, data: data)
                dataInfos.append(dataInfo(imageDataInfo, id: dataID, digest: digest, byteCount: data.count,
                                          preferredName: preferredName, fileName: fileName, pixelSize: size))
            }

            // 묶음 목록의 장표 항목
            slideComponents.append(component(slideComponent, slideID: slideID, imageID: imageID, dataID: dataID,
                                             map: map, template: template, fresh: index > 0))

            // 발표의 장표 노드
            nodes.append(node(documentArchives[nodeIndex], id: nodeID, slideID: slideID, template: template))
            if index > 0 {
                nodeUUIDEntries.append(uuidEntry(objectID: nodeID))
            }
        }

        // Document.iwa — 장표 노드를 장표 수만큼, 쇼의 장표 목록도 그만큼.
        let nodeIDs = nodes.map(\.id)
        documentArchives[showIndex] = show(documentArchives[showIndex], nodeIDs: nodeIDs, template: template)
        documentArchives.replaceSubrange(nodeIndex...nodeIndex, with: nodes)
        zip.addFile(path: "Index/Document.iwa", data: Data(IWA.compress(Archive.serialize(documentArchives))))

        // Metadata.iwa — 장표 묶음 · 그림 파일 목록을 새로.
        let slideIDs = slideComponents.compactMap(\.id)
        var rebuilt: [PB.Field] = []
        for field in package {
            switch field.number {
            case 1:
                rebuilt.append(.varint(1, nextObjectID - 1))
            case 3 where field.id == template.slideID:
                rebuilt.append(contentsOf: slideComponents)
            case 3 where field.message?.contains(where: { $0.number == 6 && $0.id == template.slideID }) == true:
                rebuilt.append(documentComponent(field, slideIDs: slideIDs, nodeUUIDEntries: nodeUUIDEntries,
                                                 template: template))
            case 4 where field.id == template.imageDataID:
                rebuilt.append(contentsOf: dataInfos)
            case 4 where field.id == template.thumbDataID:
                break
            default:
                rebuilt.append(field)
            }
        }
        package = rebuilt
        metadataArchives[0].payloads[0] = PB.encode(package)
        zip.addFile(path: "Index/Metadata.iwa", data: Data(IWA.compress(Archive.serialize(metadataArchives))))

        // 나머지 — 틀의 파일 그대로, 문서 식별자는 새로.
        for (path, data) in template.files.sorted(by: { $0.key < $1.key }) {
            zip.addFile(path: path, data: data)
        }
        let documentUUID = UUID().uuidString
        var properties = template.properties
        for key in ["documentUUID", "shareUUID", "stableDocumentUUID"] { properties[key] = documentUUID }
        properties["privateUUID"] = UUID().uuidString
        properties["isMultiPage"] = slides.count > 1
        zip.addFile(path: "Metadata/Properties.plist",
                    data: try PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0))
        zip.addFile(path: "Metadata/DocumentIdentifier", data: Data(documentUUID.utf8))

        // 파일 앱 · Finder 가 보여 줄 미리보기(없어도 열린다).
        if let firstImage {
            for (name, side) in [("preview.jpg", 1024), ("preview-web.jpg", 512), ("preview-micro.jpg", 128)] {
                if let jpeg = thumbnail(of: firstImage, maxSide: side) {
                    zip.addFile(path: name, data: jpeg)
                }
            }
        }

        try zip.write(to: outputURL)
    }

    // MARK: - 장표 안의 객체

    /// 그림 객체(TSD.ImageArchive): 놓이는 자리 · 크기와 원본 크기를 이 그림에 맞춘다.
    private static func imagePayload(_ payload: [UInt8], pixelSize: (width: Double, height: Double)) -> [UInt8] {
        let scale = min(slideWidth / pixelSize.width, slideHeight / pixelSize.height)
        let width = pixelSize.width * scale
        let height = pixelSize.height * scale
        let frameSize = PB.point(width, height)
        let naturalSize = PB.point(pixelSize.width, pixelSize.height)

        var fields = PB.parse(payload) ?? []
        // 1 = 그리는 객체 공통(DrawableArchive) ▸ 1 = 자리(GeometryArchive) ▸ 1 위치 · 2 크기
        PB.update(&fields, 1) { drawable in
            PB.update(&drawable, 1) { geometry in
                PB.set(&geometry, .bytes(1, PB.point((slideWidth - width) / 2, (slideHeight - height) / 2)))
                PB.set(&geometry, .bytes(2, frameSize))
            }
        }
        PB.set(&fields, .bytes(4, frameSize))
        PB.set(&fields, .bytes(9, naturalSize))
        // 12 = 작은 미리보기 그림. 넣지 않는다(Keynote 가 큰 그림을 그대로 쓴다).
        fields.removeAll { $0.number == 12 }
        // 19 = 글자가 그림을 비켜 갈 때 쓰는 윤곽 — 원본 크기의 네모.
        let w = pixelSize.width, h = pixelSize.height
        let corners: [(UInt64, (Double, Double)?)] = [(1, (0, 0)), (2, (w, 0)), (2, (w, h)), (2, (0, h)), (5, nil), (1, (0, 0))]
        let path = corners.map { kind, point -> PB.Field in
            var element: [PB.Field] = [.varint(1, kind)]
            if let point { element.append(.bytes(2, PB.point(point.0, point.1))) }
            return .bytes(1, PB.encode(element))
        }
        PB.set(&fields, .bytes(19, PB.encode(path)))
        return PB.encode(fields)
    }

    /// 발표자 노트의 글(TSWP.StorageArchive): 3 = 글, 5 = 문단 스타일 표(문단이 시작하는 글자 위치마다 한 줄).
    private static func notePayload(_ payload: [UInt8], text: String?) -> [UInt8] {
        var fields = PB.parse(payload) ?? []
        fields.removeAll { $0.number == 3 }
        let cleaned = noteText(text)
        guard !cleaned.isEmpty else { return PB.encode(fields) }
        PB.set(&fields, .bytes(3, Array(cleaned.utf8)))

        // 문단은 줄바꿈으로 나뉜다. 위치는 UTF-16 단위.
        var starts: [Int] = []
        var offset = 0
        for unit in cleaned.utf16 {
            offset += 1
            if unit == 0x0A { starts.append(offset) }
        }
        PB.update(&fields, 5) { table in
            // 틀에는 0번 위치 한 줄만 있다.
            table.removeAll { $0.number == 1 && ($0.message?.first(where: { $0.number == 1 })?.varint ?? 0) > 0 }
            for start in starts {
                table.append(.bytes(1, PB.encode([.varint(1, UInt64(start))])))
            }
        }
        return PB.encode(fields)
    }

    /// Keynote 의 글에서 특별한 뜻을 갖는 글자(붙임 자리 U+FFFC, 제어 문자)를 빼고 줄바꿈을 \n 으로 맞춘다.
    private static func noteText(_ text: String?) -> String {
        let unified = (text ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var scalars = String.UnicodeScalarView()
        for scalar in unified.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x09: scalars.append(scalar)
            case 0x00...0x1F, 0x7F, 0xFFFC, 0xFFFE, 0xFFFF: continue
            default: scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    // MARK: - 발표(Document.iwa)

    /// 장표 노드(KN.SlideNodeArchive): 2 = 장표, 8 = 작은 그림을 다시 그려야 함, 10 · 16 = 작은 그림.
    /// 틀의 작은 그림은 틀 장표의 것이므로 빼고 다시 그리게 한다.
    private static func node(_ original: Archive, id: UInt64, slideID: UInt64, template: Template) -> Archive {
        var archive = original
        archive.id = id
        var fields = PB.parse(archive.payloads[0]) ?? []
        PB.set(&fields, .bytes(2, PB.reference(slideID)))
        PB.set(&fields, .varint(8, 1))
        fields.removeAll { $0.number == 10 || $0.number == 16 }
        archive.payloads[0] = PB.encode(fields)
        archive.updateMessageInfo(0) { info in
            PB.set(&info, .bytes(5, PB.packed([slideID])))
            info.removeAll { $0.number == 6 }
        }
        return archive
    }

    /// 쇼(KN.ShowArchive): 3 = 장표 나무 ▸ 2 = 장표 노드들(차례대로).
    private static func show(_ original: Archive, nodeIDs: [UInt64], template: Template) -> Archive {
        var archive = original
        var fields = PB.parse(archive.payloads[0]) ?? []
        PB.update(&fields, 3) { tree in
            let position = tree.firstIndex { $0.number == 2 } ?? tree.count
            tree.removeAll { $0.number == 2 }
            tree.insert(contentsOf: nodeIDs.map { .bytes(2, PB.reference($0)) }, at: min(position, tree.count))
        }
        archive.payloads[0] = PB.encode(fields)
        archive.updateMessageInfo(0) { info in
            // 5 = 이 객체가 가리키는 객체들
            PB.update(packed: &info, 5) { ids in
                ids = ids.flatMap { $0 == template.nodeID ? nodeIDs : [$0] }
            }
        }
        return archive
    }

    // MARK: - 묶음 목록(Metadata.iwa)

    /// 장표 묶음 항목(TSP.ComponentInfo): 1 = 번호, 3 = 파일 이름, 7 = 쓰는 그림, 11 = 객체마다의 UUID.
    private static func component(_ original: PB.Field, slideID: UInt64, imageID: UInt64, dataID: UInt64,
                                  map: [UInt64: UInt64], template: Template, fresh: Bool) -> PB.Field {
        var fields = original.message ?? []
        PB.set(&fields, .varint(1, slideID))
        PB.set(&fields, .bytes(3, Array("Slide-\(slideID)".utf8)))
        fields.removeAll { $0.number == 7 && $0.id == template.thumbDataID }
        fields = fields.map { field in
            switch field.number {
            case 7 where field.id == template.imageDataID:
                return .bytes(7, PB.encode([
                    .varint(1, dataID),
                    .bytes(2, PB.encode([.varint(1, imageID), .varint(2, 1)])),
                ]))
            case 11:
                guard fresh, let objectID = field.id else { return field }
                return uuidEntry(objectID: map[objectID] ?? objectID)
            default:
                return field
            }
        }
        return .bytes(3, PB.encode(fields))
    }

    /// 발표 묶음 항목: 6 = 가리키는 다른 묶음(장표들), 7 = 쓰는 그림, 11 = 객체마다의 UUID(장표 노드 포함).
    private static func documentComponent(_ original: PB.Field, slideIDs: [UInt64], nodeUUIDEntries: [PB.Field],
                                          template: Template) -> PB.Field {
        var fields: [PB.Field] = []
        for field in original.message ?? [] {
            switch field.number {
            case 6 where field.id == template.slideID:
                fields.append(contentsOf: slideIDs.map { .bytes(6, PB.encode([.varint(1, $0)])) })
            case 7:
                // 장표 노드가 쓰던 작은 그림은 뺐다.
                var reference = field.message ?? []
                reference.removeAll { $0.number == 2 && $0.id == template.nodeID }
                fields.append(.bytes(7, PB.encode(reference)))
            case 11 where field.id == template.nodeID:
                fields.append(field)
                fields.append(contentsOf: nodeUUIDEntries)
            default:
                fields.append(field)
            }
        }
        return .bytes(3, PB.encode(fields))
    }

    private static func uuidEntry(objectID: UInt64) -> PB.Field {
        .bytes(11, PB.encode([
            .varint(1, objectID),
            .bytes(2, PB.encode([.varint(1, .random(in: 1...UInt64.max)), .varint(2, .random(in: 1...UInt64.max))])),
        ]))
    }

    /// 그림 파일 항목(TSP.DataInfo): 1 = 번호, 2 = SHA-1, 3 = 원래 이름, 4 = Data/ 안의 이름, 10 = 그림 크기, 18 = 바이트 수.
    private static func dataInfo(_ original: PB.Field, id: UInt64, digest: [UInt8], byteCount: Int, preferredName: String,
                                 fileName: String, pixelSize: (width: Double, height: Double)) -> PB.Field {
        var fields = original.message ?? []
        PB.set(&fields, .varint(1, id))
        PB.set(&fields, .bytes(2, digest))
        PB.set(&fields, .bytes(3, Array(preferredName.utf8)))
        PB.set(&fields, .bytes(4, Array(fileName.utf8)))
        PB.update(&fields, 10) { attributes in
            PB.update(&attributes, 100) { image in
                PB.set(&image, .bytes(1, PB.point(pixelSize.width, pixelSize.height)))
            }
        }
        PB.set(&fields, .varint(18, UInt64(byteCount)))
        return .bytes(4, PB.encode(fields))
    }

    // MARK: - 미리보기

    private static func thumbnail(of data: Data, maxSide: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

// MARK: - 틀

private struct Template {
    /// 그대로 옮겨 담는 파일(경로 → 내용)
    let files: [String: Data]
    /// 풀어 둔 .iwa 세 개
    let slide: [UInt8]
    let document: [UInt8]
    let metadata: [UInt8]
    /// Metadata/Properties.plist
    let properties: [String: Any]
    let slideID: UInt64
    let nodeID: UInt64
    let showID: UInt64
    let imageID: UInt64
    let noteStorageID: UInt64
    let imageDataID: UInt64
    let thumbDataID: UInt64

    init(url: URL?) throws {
        guard let url = url ?? Bundle.module.url(forResource: "KeynoteTemplate", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let files = root["files"] as? [String: Data],
              let slide = root["slide"] as? Data,
              let document = root["document"] as? Data,
              let metadata = root["metadata"] as? Data,
              let properties = root["properties"] as? [String: Any]
        else { throw KeynoteExporter.ExportError.templateUnreadable }

        func id(_ key: String) throws -> UInt64 {
            guard let number = root[key] as? NSNumber else { throw KeynoteExporter.ExportError.templateUnreadable }
            return number.uint64Value
        }
        self.files = files
        self.slide = Array(slide)
        self.document = Array(document)
        self.metadata = Array(metadata)
        self.properties = properties
        slideID = try id("slideID")
        nodeID = try id("nodeID")
        showID = try id("showID")
        imageID = try id("imageID")
        noteStorageID = try id("noteStorageID")
        imageDataID = try id("imageDataID")
        thumbDataID = try id("thumbDataID")
    }
}

// MARK: - .iwa 안의 객체

/// .iwa 를 풀면 객체가 줄지어 있다: [길이][머리(TSP.ArchiveInfo)][본문...].
/// 머리: 1 = 객체 번호, 2 = 본문마다 하나씩(TSP.MessageInfo — 1 종류, 3 길이, 5 가리키는 객체들, 6 가리키는 그림들).
private struct Archive {
    var info: [PB.Field]
    var payloads: [[UInt8]]

    var id: UInt64 {
        get { info.first { $0.number == 1 }?.varint ?? 0 }
        set { PB.set(&info, .varint(1, newValue)) }
    }

    static func parseAll(_ raw: [UInt8]) throws -> [Archive] {
        var archives: [Archive] = []
        var position = 0
        while position < raw.count {
            guard let length = PB.readVarint(raw, &position), position + Int(length) <= raw.count,
                  let info = PB.parse(Array(raw[position..<position + Int(length)]))
            else { throw KeynoteExporter.ExportError.templateUnreadable }
            position += Int(length)
            var payloads: [[UInt8]] = []
            for message in info where message.number == 2 {
                guard let size = message.message?.first(where: { $0.number == 3 })?.varint,
                      position + Int(size) <= raw.count
                else { throw KeynoteExporter.ExportError.templateUnreadable }
                payloads.append(Array(raw[position..<position + Int(size)]))
                position += Int(size)
            }
            archives.append(Archive(info: info, payloads: payloads))
        }
        return archives
    }

    /// 머리에 적힌 본문 길이를 지금 본문에 맞춰 다시 적으며 잇는다.
    static func serialize(_ archives: [Archive]) -> [UInt8] {
        var out: [UInt8] = []
        for archive in archives {
            var info = archive.info
            var index = 0
            for i in info.indices where info[i].number == 2 {
                var message = info[i].message ?? []
                PB.set(&message, .varint(3, UInt64(archive.payloads[index].count)))
                info[i] = .bytes(2, PB.encode(message))
                index += 1
            }
            let header = PB.encode(info)
            PB.appendVarint(&out, UInt64(header.count))
            out.append(contentsOf: header)
            for payload in archive.payloads { out.append(contentsOf: payload) }
        }
        return out
    }

    /// index 번째 본문의 MessageInfo 를 고친다.
    mutating func updateMessageInfo(_ index: Int, _ change: (inout [PB.Field]) -> Void) {
        var seen = 0
        for i in info.indices where info[i].number == 2 {
            if seen == index {
                var message = info[i].message ?? []
                change(&message)
                info[i] = .bytes(2, PB.encode(message))
                return
            }
            seen += 1
        }
    }

    /// 번호 바꿈표대로 이 객체의 번호와, 본문 · 머리에서 가리키는 번호를 모두 바꾼다.
    /// - Parameter droppingData: 가리키는 그림 목록에서 뺄 그림 번호.
    func remapped(_ map: [UInt64: UInt64], droppingData: UInt64) -> Archive {
        var archive = self
        archive.id = map[id] ?? id
        archive.payloads = payloads.map { PB.remapReferences($0, map) ?? $0 }
        for index in payloads.indices {
            archive.updateMessageInfo(index) { message in
                PB.update(packed: &message, 5) { ids in ids = ids.map { map[$0] ?? $0 } }
                PB.update(packed: &message, 6) { ids in
                    ids = ids.filter { $0 != droppingData }.map { map[$0] ?? $0 }
                }
            }
        }
        return archive
    }
}

// MARK: - Snappy 틀(.iwa)

private enum IWA {
    /// .iwa 는 [0x00][3바이트 길이][Snappy 덩어리] 의 연속이다. 누르지 않고 '그대로(literal)' 덩어리로만 쓴다 —
    /// 장표 파일은 1KB 남짓이라 누를 것이 없고, 그림은 여기 들지 않는다.
    static func compress(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var position = 0
        while position < raw.count {
            let count = min(raw.count - position, 65_536)
            var block: [UInt8] = []
            PB.appendVarint(&block, UInt64(count))
            if count <= 60 {
                block.append(UInt8((count - 1) << 2))
            } else if count <= 256 {
                block.append(60 << 2)
                block.append(UInt8(count - 1))
            } else {
                block.append(61 << 2)
                block.append(UInt8((count - 1) & 0xFF))
                block.append(UInt8((count - 1) >> 8))
            }
            block.append(contentsOf: raw[position..<position + count])
            out.append(0)
            out.append(UInt8(block.count & 0xFF))
            out.append(UInt8((block.count >> 8) & 0xFF))
            out.append(UInt8((block.count >> 16) & 0xFF))
            out.append(contentsOf: block)
            position += count
        }
        return out
    }
}

// MARK: - protobuf

/// 스키마 없이 protobuf 를 읽고 쓴다(필드 번호와 값만).
private enum PB {
    enum Value {
        case varint(UInt64)
        case fixed64([UInt8])
        case bytes([UInt8])
        case fixed32([UInt8])
    }

    struct Field {
        var number: Int
        var value: Value

        static func varint(_ number: Int, _ value: UInt64) -> Field { Field(number: number, value: .varint(value)) }
        static func bytes(_ number: Int, _ value: [UInt8]) -> Field { Field(number: number, value: .bytes(value)) }

        var varint: UInt64? {
            if case .varint(let value) = value { return value }
            return nil
        }

        /// 값이 안에 든 메시지일 때 그 필드들.
        var message: [Field]? {
            if case .bytes(let bytes) = value { return PB.parse(bytes) }
            return nil
        }

        /// 안에 든 메시지의 1번 필드 — 번호(id)로 쓰이는 자리.
        var id: UInt64? { message?.first { $0.number == 1 }?.varint }
    }

    static func readVarint(_ bytes: [UInt8], _ position: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while position < bytes.count, shift < 64 {
            let byte = bytes[position]
            position += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }

    static func appendVarint(_ out: inout [UInt8], _ value: UInt64) {
        var value = value
        while value >= 0x80 {
            out.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        out.append(UInt8(value))
    }

    /// 메시지가 아니면(끝이 맞지 않으면) nil.
    static func parse(_ bytes: [UInt8]) -> [Field]? {
        var fields: [Field] = []
        var position = 0
        while position < bytes.count {
            guard let key = readVarint(bytes, &position), key >> 3 > 0, key >> 3 < 1 << 29 else { return nil }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let value = readVarint(bytes, &position) else { return nil }
                fields.append(Field(number: number, value: .varint(value)))
            case 1:
                guard position + 8 <= bytes.count else { return nil }
                fields.append(Field(number: number, value: .fixed64(Array(bytes[position..<position + 8]))))
                position += 8
            case 2:
                guard let length = readVarint(bytes, &position), length <= UInt64(bytes.count - position) else { return nil }
                fields.append(Field(number: number, value: .bytes(Array(bytes[position..<position + Int(length)]))))
                position += Int(length)
            case 5:
                guard position + 4 <= bytes.count else { return nil }
                fields.append(Field(number: number, value: .fixed32(Array(bytes[position..<position + 4]))))
                position += 4
            default:
                return nil
            }
        }
        return fields
    }

    static func encode(_ fields: [Field]) -> [UInt8] {
        var out: [UInt8] = []
        for field in fields {
            let key = UInt64(field.number) << 3
            switch field.value {
            case .varint(let value):
                appendVarint(&out, key)
                appendVarint(&out, value)
            case .fixed64(let bytes):
                appendVarint(&out, key | 1)
                out.append(contentsOf: bytes)
            case .bytes(let bytes):
                appendVarint(&out, key | 2)
                appendVarint(&out, UInt64(bytes.count))
                out.append(contentsOf: bytes)
            case .fixed32(let bytes):
                appendVarint(&out, key | 5)
                out.append(contentsOf: bytes)
            }
        }
        return out
    }

    /// 같은 번호의 첫 필드를 바꾼다. 없으면 번호 차례에 맞춰 끼운다.
    static func set(_ fields: inout [Field], _ field: Field) {
        if let index = fields.firstIndex(where: { $0.number == field.number }) {
            fields[index] = field
        } else {
            let index = fields.firstIndex { $0.number > field.number } ?? fields.count
            fields.insert(field, at: index)
        }
    }

    /// number 번 필드(안에 든 메시지)를 풀어 고치고 다시 넣는다. 그 필드가 없으면 아무것도 하지 않는다.
    static func update(_ fields: inout [Field], _ number: Int, _ change: (inout [Field]) -> Void) {
        guard let index = fields.firstIndex(where: { $0.number == number }),
              var inner = fields[index].message else { return }
        change(&inner)
        fields[index] = .bytes(number, encode(inner))
    }

    /// number 번 필드(촘촘히 이어 적은 varint 목록)를 고친다. 비면 필드를 뺀다.
    static func update(packed fields: inout [Field], _ number: Int, _ change: (inout [UInt64]) -> Void) {
        guard let index = fields.firstIndex(where: { $0.number == number }),
              case .bytes(let bytes) = fields[index].value else { return }
        var values: [UInt64] = []
        var position = 0
        while position < bytes.count {
            guard let value = readVarint(bytes, &position) else { return }
            values.append(value)
        }
        change(&values)
        if values.isEmpty {
            fields.remove(at: index)
        } else {
            fields[index] = .bytes(number, packed(values))
        }
    }

    static func packed(_ values: [UInt64]) -> [UInt8] {
        var out: [UInt8] = []
        for value in values { appendVarint(&out, value) }
        return out
    }

    /// 다른 객체 · 그림을 가리키는 값(TSP.Reference / DataReference): { 1: 번호 }
    static func reference(_ id: UInt64) -> [UInt8] {
        encode([.varint(1, id)])
    }

    /// 점 · 크기: { 1: float, 2: float }
    static func point(_ x: Double, _ y: Double) -> [UInt8] {
        func float(_ value: Double) -> [UInt8] {
            withUnsafeBytes(of: Float(value).bitPattern.littleEndian) { Array($0) }
        }
        return encode([Field(number: 1, value: .fixed32(float(x))), Field(number: 2, value: .fixed32(float(y)))])
    }

    /// 메시지 안을 끝까지 내려가며 { 1: 번호 } 꼴의 참조 가운데 바꿈표에 있는 번호를 바꾼다.
    /// 바뀐 것이 없으면 nil — 손대지 않은 곳은 원래 바이트 그대로 둔다.
    static func remapReferences(_ bytes: [UInt8], _ map: [UInt64: UInt64]) -> [UInt8]? {
        guard !map.isEmpty, var fields = parse(bytes) else { return nil }
        var changed = false
        for index in fields.indices {
            guard case .bytes(let inner) = fields[index].value, !inner.isEmpty else { continue }
            if let sub = parse(inner), sub.count == 1, sub[0].number == 1, let old = sub[0].varint, let new = map[old] {
                fields[index].value = .bytes(reference(new))
                changed = true
            } else if let replaced = remapReferences(inner, map) {
                fields[index].value = .bytes(replaced)
                changed = true
            }
        }
        return changed ? encode(fields) : nil
    }
}
