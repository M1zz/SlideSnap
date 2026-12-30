//
//  DuplicateSlides.swift
//  SlideSnap
//
//  겹친 장표 정리. 같은 장표를 여러 번 찍었을 때(손으로 다시 찍음 · 사진에서 가져옴 · 이어 찍음)
//  묶어서 보여 주고, 묶음마다 한 장만 남긴다.
//
//  판정은 두 가지를 같이 본다.
//    - 글자: 읽어 둔 장표 글자가 충분하면 낱말이 얼마나 겹치는지(자카드).
//      같은 틀을 쓰는 덱은 그림이 비슷해도 글자가 다르므로, 글자가 있으면 글자가 먼저다.
//    - 그림: 16×16 밝기 지문의 평균 차이. 글자가 없거나 적은 장표(사진 · 도표)는 그림만 엄격하게 본다.
//  틀려도 바로 지우지 않는다 — 묶음을 보여 주고 사람이 누른다.
//

import SwiftUI
import LeeoKit
import SlideSnapModels

// MARK: - 판정

enum DuplicateSlides {
    /// 한 장표에서 뽑은 판정 재료.
    struct Features: Sendable {
        let id: UUID
        let words: Set<String>
        /// 평균을 뺀 16×16 밝기. 그림을 못 읽었으면 nil.
        let signature: [Float]?
        let sharpness: Double
        let hasMemo: Bool
    }

    /// 묶음 하나. `keep` 은 기본으로 남길 장표.
    struct Group: Identifiable, Equatable {
        var slideIDs: [UUID]
        var keep: UUID
        var id: UUID { slideIDs[0] }
    }

    /// 글자로 판정하려면 양쪽 다 이만큼은 낱말이 있어야 한다.
    static let minWords = 5
    /// 글자가 이만큼 겹치면 같은 장표.
    static let wordOverlap = 0.8
    /// 글자가 겹칠 때 그림이 이보다 다르면 같은 장표로 보지 않는다(같은 제목 · 다른 도표).
    static let looseImageDistance: Float = 28
    /// 글자 없이 그림만으로 같다고 볼 차이.
    static let strictImageDistance: Float = 6

    static let signatureEdge = 16

    static func words(in text: String?) -> Set<String> {
        guard let text else { return [] }
        let parts = text.lowercased().split { !($0.isLetter || $0.isNumber) }
        return Set(parts.filter { $0.count >= 2 }.map(String.init))
    }

    static func isDuplicate(_ a: Features, _ b: Features) -> Bool {
        let distance: Float? = {
            guard let x = a.signature, let y = b.signature, x.count == y.count, !x.isEmpty else { return nil }
            var sum: Float = 0
            for i in x.indices { sum += abs(x[i] - y[i]) }
            return sum / Float(x.count)
        }()
        if a.words.count >= minWords, b.words.count >= minWords {
            let shared = a.words.intersection(b.words).count
            let all = a.words.union(b.words).count
            guard Double(shared) / Double(all) >= wordOverlap else { return false }
            // 그림을 못 읽었으면 글자만으로 정한다.
            return distance.map { $0 <= looseImageDistance } ?? true
        }
        // 한쪽에만 글자가 넉넉하면 다른 장표다.
        guard a.words.count < minWords, b.words.count < minWords, let distance else { return false }
        return distance <= strictImageDistance
    }

    /// 순서대로 보며, 묶음의 첫 장표와 같으면 그 묶음에 넣는다.
    /// (A≈B, B≈C 라고 A 와 C 를 엮지 않는다 — 조금씩 달라지는 장표가 한 묶음이 되는 것을 막는다.)
    static func groups(_ slides: [Features]) -> [Group] {
        var buckets: [[Features]] = []
        for slide in slides {
            if let index = buckets.firstIndex(where: { isDuplicate($0[0], slide) }) {
                buckets[index].append(slide)
            } else {
                buckets.append([slide])
            }
        }
        return buckets.filter { $0.count > 1 }.map { bucket in
            Group(slideIDs: bucket.map(\.id), keep: keeper(in: bucket))
        }
    }

    /// 남길 장표: 메모가 있는 것 먼저, 그다음 가장 또렷한 것, 같으면 먼저 찍은 것.
    static func keeper(in bucket: [Features]) -> UUID {
        var best = bucket[0]
        for slide in bucket.dropFirst() {
            if slide.hasMemo != best.hasMemo {
                if slide.hasMemo { best = slide }
            } else if slide.sharpness > best.sharpness {
                best = slide
            }
        }
        return best.id
    }

    /// 그림에서 16×16 밝기 지문을 만든다. 노출 차이에 덜 흔들리게 평균을 뺀다.
    static func signature(of image: UIImage) -> [Float]? {
        guard let cg = image.cgImage else { return nil }
        let edge = signatureEdge
        var gray = [UInt8](repeating: 0, count: edge * edge)
        guard let context = CGContext(
            data: &gray, width: edge, height: edge,
            bitsPerComponent: 8, bytesPerRow: edge,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: edge, height: edge))
        let mean = gray.reduce(Float(0)) { $0 + Float($1) } / Float(gray.count)
        return gray.map { Float($0) - mean }
    }
}

// MARK: - 화면

/// 발표 ▸ 더 보기 ▸ 겹친 장표 정리.
struct DuplicateSlidesView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    let presentationID: UUID

    /// nil 이면 아직 찾는 중.
    @State private var groups: [DuplicateSlides.Group]?

    private var slides: [Slide] { store.presentation(presentationID)?.slides ?? [] }

    private var removeCount: Int {
        (groups ?? []).reduce(0) { $0 + $1.slideIDs.count - 1 }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let groups {
                    if groups.isEmpty {
                        ContentUnavailableView("겹친 장표가 없어요", systemImage: "checkmark.circle")
                    } else {
                        list(groups)
                    }
                } else {
                    LeeoSkeletonRows()
                        .padding()
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .navigationTitle("겹친 장표 정리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if removeCount > 0 {
                    Button(role: .destructive) {
                        removeDuplicates()
                    } label: {
                        Text("겹친 \(removeCount)장 지우기")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding()
                    .background(.bar)
                }
            }
        }
        .task { await find() }
    }

    private func list(_ groups: [DuplicateSlides.Group]) -> some View {
        List {
            Section {
                ForEach(groups) { group in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(group.slideIDs, id: \.self) { id in
                                thumb(id, in: group)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } footer: {
                Text("묶음마다 가장 또렷한 장표를 남겨요. 다른 장표를 남기려면 눌러서 고르세요.")
            }
        }
    }

    @ViewBuilder
    private func thumb(_ id: UUID, in group: DuplicateSlides.Group) -> some View {
        if let index = slides.firstIndex(where: { $0.id == id }) {
            let slide = slides[index]
            let kept = group.keep == id
            Button {
                keep(id, in: group)
            } label: {
                SlideThumb(image: store.loadImage(slide.thumbFile), placeholderIcon: "photo")
                    .frame(width: 112, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .opacity(kept ? 1 : 0.45)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(kept ? Color.accentColor : .clear, lineWidth: 3)
                    )
                    .overlay(alignment: .bottomLeading) {
                        Text(verbatim: "\(index + 1)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(4)
                    }
                    .overlay(alignment: .topTrailing) {
                        if slide.memo != nil { MemoBadge().padding(4) }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("장표 \(index + 1)"))
            .accessibilityAddTraits(kept ? [.isSelected] : [])
        }
    }

    private func keep(_ id: UUID, in group: DuplicateSlides.Group) {
        guard let index = groups?.firstIndex(where: { $0.id == group.id }) else { return }
        groups?[index].keep = id
    }

    private func find() async {
        // 그림은 메인에서 읽고(보관함 캐시), 계산은 밖에서 한다.
        let inputs = slides.map { slide in
            (slide: slide, image: store.loadImage(slide.thumbFile))
        }
        let found = await Task.detached(priority: .userInitiated) {
            DuplicateSlides.groups(inputs.map { input in
                DuplicateSlides.Features(
                    id: input.slide.id,
                    words: DuplicateSlides.words(in: input.slide.recognizedText),
                    signature: input.image.flatMap(DuplicateSlides.signature(of:)),
                    sharpness: input.image?.sharpnessVariance() ?? 0,
                    hasMemo: input.slide.memo != nil
                )
            })
        }.value
        groups = found
    }

    private func removeDuplicates() {
        var remove = Set<UUID>()
        for group in groups ?? [] {
            // 지워지는 장표에 적어 둔 메모는 남는 장표로 옮긴다.
            var memos: [String] = []
            for id in [group.keep] + group.slideIDs.filter({ $0 != group.keep }) {
                if let memo = slides.first(where: { $0.id == id })?.memo, !memos.contains(memo) { memos.append(memo) }
            }
            if memos.count > 1 {
                store.setMemo(memos.joined(separator: "\n"), slideID: group.keep, presentationID: presentationID)
            }
            remove.formUnion(group.slideIDs.filter { $0 != group.keep })
        }
        store.deleteSlides(remove, from: presentationID)
        dismiss()
    }
}
