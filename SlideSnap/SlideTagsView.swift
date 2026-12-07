import SwiftUI

/// 장표 한 장에 태그를 달고 떼는 화면. 지금까지 쓴 태그를 한 번 눌러 달고, 맨 아래에서 새 태그를 만든다.
/// 태그를 다는 것은 Pro 기능이다. 이미 단 태그를 떼는 것은 늘 된다.
struct SlideTagsView: View {

    @EnvironmentObject private var store: Store
    @ObservedObject private var purchases = PurchaseManager.shared
    @Environment(\.dismiss) private var dismiss

    let presentationID: UUID
    let slideID: UUID

    /// 이 화면에 보이는 태그. 떼는 순간 줄이 사라지지 않게 열 때의 목록을 쥐고 있는다.
    @State private var choices: [String] = []
    @State private var newTag = ""
    @State private var paywallFeature: ProFeature?

    private var slide: Slide? {
        store.presentation(presentationID)?.slides.first { $0.id == slideID }
    }

    var body: some View {
        NavigationStack {
            List {
                if !choices.isEmpty {
                    Section {
                        ForEach(choices, id: \.self) { tag in
                            let on = slide?.hasTag(tag) ?? false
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
                    Text("태그를 단 장표는 발표 화면에서 그 태그만 골라 모아 볼 수 있어요.")
                }
            }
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
        .onAppear {
            choices = store.allTags
        }
    }

    private func set(_ tag: String, on: Bool) {
        guard !on || purchases.allows(.tags) else {
            paywallFeature = .tags
            return
        }
        store.setTag(tag, on: on, slideID: slideID, presentationID: presentationID)
    }

    private func add() {
        guard let name = SlideTag.clean(newTag) else { return }
        guard purchases.allows(.tags) else {
            paywallFeature = .tags
            return
        }
        store.setTag(name, on: true, slideID: slideID, presentationID: presentationID)
        // 이미 있던 태그와 같은 이름이면 그 줄에 체크만 된다.
        if !choices.contains(where: { SlideTag.same($0, name) }) {
            choices.append(store.allTags.first { SlideTag.same($0, name) } ?? name)
        }
        newTag = ""
    }
}
