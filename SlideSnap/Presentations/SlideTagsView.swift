import SwiftUI
import LeeoKit
import SlideSnapModels

/// 장표 한 장, 또는 발표 자체에 태그를 달고 떼는 화면. 지금까지 쓴 태그를 한 번 눌러 달고, 맨 아래에서 새 태그를 만든다.
/// 태그 줄을 길게 누르거나 옆으로 밀면 그 태그에 날짜를 건다("기말고사" 를 12월 20일까지).
/// 태그를 달고 날짜를 거는 것은 Pro 기능이다. 이미 단 태그를 떼는 것은 늘 된다.
struct SlideTagsView: View {

    @EnvironmentObject private var store: Store
    @ObservedObject private var purchases = PurchaseManager.shared
    @Environment(\.dismiss) private var dismiss

    let presentationID: UUID
    /// nil 이면 발표 자체에 단다.
    var slideID: UUID?

    /// 이 화면에 보이는 태그. 떼는 순간 줄이 사라지지 않게 열 때의 목록을 쥐고 있는다.
    @State private var choices: [String] = []
    @State private var newTag = ""
    @State private var paywallFeature: ProFeature?
    @State private var datingTag: DatingTag?

    private func has(_ tag: String) -> Bool {
        guard let presentation = store.presentation(presentationID) else { return false }
        guard let slideID else { return presentation.hasOwnTag(tag) }
        return presentation.slides.first { $0.id == slideID }?.hasTag(tag) ?? false
    }

    var body: some View {
        NavigationStack {
            List {
                if !choices.isEmpty {
                    Section {
                        ForEach(choices, id: \.self) { tag in
                            let on = has(tag)
                            let due = store.date(forTag: tag)
                            Button {
                                set(tag, on: !on)
                            } label: {
                                HStack {
                                    Label {
                                        Text(verbatim: tag).foregroundStyle(.primary)
                                    } icon: {
                                        Image(systemName: on ? "tag.fill" : "tag")
                                    }
                                    Spacer()
                                    if let due, let left = SlideTag.dueLabel(due) {
                                        Text(verbatim: left)
                                            .font(.body)
                                            .foregroundStyle(.secondary)
                                    }
                                    if on {
                                        Image(systemName: "checkmark")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.tint)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .swipeActions(edge: .trailing) {
                                dateButton(tag).tint(.orange)
                            }
                            .contextMenu {
                                dateButton(tag)
                                if due != nil {
                                    Button(role: .destructive) {
                                        store.setDate(nil, forTag: tag)
                                    } label: {
                                        Label("날짜 지우기", systemImage: "calendar.badge.minus")
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        TextField("새 태그", text: $newTag)
                            .submitLabel(.done)
                            .onSubmit(add)
                        Button("추가", action: add)
                            .disabled(SlideTag.clean(newTag) == nil)
                    }
                } footer: {
                    if slideID != nil {
                        Text("태그를 단 장표는 발표 화면에서 그 태그만 골라 모아 볼 수 있어요.")
                    }
                }
            }
            .leeoDepth(datingTag != nil)
            .navigationTitle("태그")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .paywall(for: $paywallFeature)
        .sheet(item: $datingTag) { tag in
            TagDateSheet(tag: tag.name, date: store.date(forTag: tag.name) ?? .now) {
                store.setDate($0, forTag: tag.name)
            }
        }
        .onAppear {
            choices = store.allTags
        }
    }

    private func set(_ tag: String, on: Bool) {
        guard !on || purchases.allows(.tags) else {
            paywallFeature = .tags
            return
        }
        apply(tag, on: on)
    }

    private func apply(_ tag: String, on: Bool) {
        if let slideID {
            store.setTag(tag, on: on, slideID: slideID, presentationID: presentationID)
        } else {
            store.setTag(tag, on: on, presentationID: presentationID)
        }
    }

    private func dateButton(_ tag: String) -> some View {
        Button {
            if purchases.allows(.tags) { datingTag = DatingTag(name: tag) } else { paywallFeature = .tags }
        } label: {
            Label("날짜 정하기", systemImage: ProFeature.tags.icon("calendar"))
        }
    }

    private func add() {
        guard let name = SlideTag.clean(newTag) else { return }
        guard purchases.allows(.tags) else {
            paywallFeature = .tags
            return
        }
        apply(name, on: true)
        // 이미 있던 태그와 같은 이름이면 그 줄에 체크만 된다.
        if !choices.contains(where: { SlideTag.same($0, name) }) {
            choices.append(store.allTags.first { SlideTag.same($0, name) } ?? name)
        }
        newTag = ""
    }
}

// MARK: - 태그 날짜

struct DatingTag: Identifiable {
    let name: String
    var id: String { name }
}

/// 태그에 날짜를 거는 달력. 제목이 태그 이름이다.
struct TagDateSheet: View {
    let tag: String
    @State var date: Date
    let onSave: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DatePicker(selection: $date, displayedComponents: .date) { Text(verbatim: tag) }
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal)
                .navigationTitle(Text(verbatim: tag))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("저장") {
                            onSave(date)
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
