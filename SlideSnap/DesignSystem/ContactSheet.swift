//
//  ContactSheet.swift
//  SlideSnap
//
//  새 디자인 "밀착 인화지와 초록 모서리" 의 색과 조각들.
//  설정 ▸ 앞으로 만들 기능 ▸ 새 디자인(`design.new`)을 켰을 때만 쓰인다. 기본은 꺼짐이고, 꺼져 있으면 지금 화면 그대로다.
//
//  규칙
//  - 새 화면은 라이트 모드에서도 늘 검다(불 꺼진 강의실). 밝은 것은 장표뿐이다.
//  - 초록은 "잡았다" 는 뜻 하나: 셔터, 모서리 꺾쇠, 알았어요, 고른 것.
//  - 번호 · 날짜는 필름 가장자리 글자처럼 고정폭 글꼴.
//  - 그림자 · 기울임 · 둥근 카드 · 알약 단추를 쓰지 않는다.
//
//  새 디자인을 모두에게 낼 때: 각 화면의 `newDesign` 분기에서 지금 화면 쪽을 지우고 이 스위치를 없앤다.
//

import SwiftUI
import LeeoKit
import SlideSnapModels

enum Contact {
    /// `@AppStorage` 열쇠. 로드맵 항목 `LeeoRoadmapItem.newDesign()` 의 스위치와 같은 값이다.
    static let switchKey = LeeoPreview.key("design.new")

    // 색은 Assets 의 colorset(기본 · 고대비 · 다크 · 다크 고대비). 늘 검은 화면이라 라이트와 다크 값이 같다.
    /// 암실 검정 — 바탕
    static let ink = Color("ContactInk")
    /// 스크린 흰색 — 글자 · 테두리 단추 (검정 위 18:1)
    static let paper = Color("ContactPaper")
    /// 필름 회색 — 번호 · 날짜 (검정 위 7:1)
    static let film = Color("ContactFilm")
    /// 모서리 초록 — 잡았다 (검정 위 10:1)
    static let green = Color("ContactGreen")
    /// 초록 위 글자 (9.5:1)
    static let onGreen = Color("ContactOnGreen")
    /// 줄 · 빈 칸
    static let line = Color("ContactLine")

    static func mono(_ style: Font.TextStyle) -> Font { .system(style, design: .monospaced) }

    /// 칸 번호: 01, 02 …
    static func number(_ n: Int) -> String { String(format: "%02d", n) }

    /// 필름 가장자리에 적는 날짜. `time` 이면 시각까지.
    static func date(_ date: Date, time: Bool) -> String {
        (time ? dateTimeFormatter : dateOnlyFormatter).string(from: date)
    }

    /// 칸마다 그리므로 한 번 만들어 같이 쓴다.
    private static let dateTimeFormatter = formatter("yMdEHHmm")
    private static let dateOnlyFormatter = formatter("yMdE")

    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
}

// MARK: - 인화지 한 칸

/// 장표 한 칸: 16:10 그림 아래에 번호. 아는 장표에는 초록 점, 고른 장표에는 초록 테.
struct ContactFrame<Badges: View>: View {
    let image: UIImage?
    let number: Int
    var known = false
    var selected = false
    @ViewBuilder var badges: Badges

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Color.clear
                .aspectRatio(16.0 / 10.0, contentMode: .fit)
                .overlay { SlideThumb(image: image, placeholder: Contact.line) }
                .clipped()
                .overlay { badges }
                .overlay(alignment: .topTrailing) {
                    if known {
                        Circle()
                            .fill(Contact.green)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Contact.ink, lineWidth: 1.5))
                            .padding(3)
                            .accessibilityLabel("알았어요")
                    }
                }
                .overlay {
                    if selected {
                        Rectangle()
                            .stroke(Contact.green, lineWidth: 2)
                            .padding(-3)
                    }
                }
            Text(verbatim: Contact.number(number))
                .font(Contact.mono(.caption2))
                .foregroundStyle(Contact.film)
                .accessibilityLabel(Text("장표 \(number)"))
        }
    }
}

extension ContactFrame where Badges == EmptyView {
    init(image: UIImage?, number: Int, known: Bool = false, selected: Bool = false) {
        self.init(image: image, number: number, known: known, selected: selected) { EmptyView() }
    }
}

// MARK: - 강의 한 줄

/// 강의 목록의 한 줄: 제목 · 장 수 · 날짜, 그 아래 번호 붙은 장표가 한 줄로 선다.
struct ContactLectureRow: View {
    let presentation: Presentation
    /// 펼친 화면의 결과 쪽에 열려 있는 강의인가.
    var shown = false
    /// 합치려고 고르는 중이면 골랐는지, 아니면 nil.
    var picked: Bool?
    let image: (String) -> UIImage?

    /// 한 줄에 세울 장표 수. 넘치는 칸은 화면 끝에서 잘린다(필름처럼).
    private static let stripLimit = 14

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let picked {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(picked ? Contact.green : Contact.film)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(presentation.title)
                        .font(.headline)
                        .foregroundStyle(Contact.paper)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(presentation.slides.count)장")
                        .font(Contact.mono(.caption))
                        .foregroundStyle(Contact.film)
                }
                Text(verbatim: Contact.date(presentation.createdAt, time: true))
                    .font(Contact.mono(.caption2))
                    .foregroundStyle(Contact.film)
                if !presentation.slides.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(Array(presentation.slides.prefix(Self.stripLimit).enumerated()), id: \.element.id) { index, slide in
                            ContactFrame(image: image(slide.thumbFile), number: index + 1,
                                         known: slide.studyMark == .known)
                                .frame(width: 58)
                        }
                    }
                    // minWidth 0 이 없으면 넘치는 칸만큼 줄 전체가 넓어진다.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .padding(.top, 5)
                    .accessibilityHidden(true)
                }
            }
        }
        .padding(.leading, shown ? 10 : 0)
        .overlay(alignment: .leading) {
            if shown { Rectangle().fill(Contact.green).frame(width: 3) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 셔터

/// 아래 가운데 큰 셔터 하나 — "장표 찍기".
struct ContactShutter: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().stroke(Contact.green, lineWidth: 3).frame(width: 64, height: 64)
                    Circle().fill(Contact.paper).frame(width: 49, height: 49)
                }
                Text("장표 찍기")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Contact.paper)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 단추

/// 꽉 찬 단추. 초록은 "잡았다" 는 뜻일 때만 쓰고, 그 밖의 으뜸 단추는 흰색이다.
struct ContactFillButtonStyle: ButtonStyle {
    var green = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(green ? Contact.onGreen : Contact.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(green ? Contact.green : Contact.paper, in: RoundedRectangle(cornerRadius: 4))
            .opacity(configuration.isPressed ? 0.7 : (isEnabled ? 1 : 0.4))
            .contentShape(Rectangle())
    }
}

/// 테두리 단추 — 흰 테, 흰 글자.
struct ContactOutlineButtonStyle: ButtonStyle {
    var fills = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(Contact.paper)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 50)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Contact.paper, lineWidth: 1.5))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - 초록 모서리

/// 장표 네 귀퉁이의 꺾쇠 — 카메라가 모서리를 잡았을 때와 같은 모양.
struct ContactCorners: Shape {
    var arm: CGFloat = 16
    /// 장표 바깥으로 내미는 거리
    var outset: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: -outset, dy: -outset)
        var path = Path()
        for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                 (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0), (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0)] {
            path.move(to: CGPoint(x: corner.x + arm * dx, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * dy))
        }
        return path
    }
}
