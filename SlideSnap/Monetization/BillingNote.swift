//
//  BillingNote.swift
//  SlideSnap
//
//  결제 단추 바로 위 한 줄. 지금 낼 값, 다음에 낼 날과 값, 해지할 수 있다는 것을 결제 창이 뜨기 전에 말한다.
//  결제 창에서 돌아서는 사람이 많아 넣었다(2027-01-01). 첫 해 할인을 받는 사람에게는 할인된 값이 지금 낼 값이다.
//

import SwiftUI
import StoreKit

struct BillingNote: View {
    let product: Product
    /// 할인 대상인지 읽은 상품. 읽기 전에는 틀린 값을 잠깐이라도 보이지 않게 비워 둔다.
    @State private var line: (id: String, text: String)?

    var body: some View {
        Text(line?.id == product.id ? line?.text ?? " " : " ")
            .font(.body)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .task(id: product.id) {
                let text = await Self.text(for: product)
                // 먼저 고른 상품의 답이 늦게 와서 지금 고른 상품의 줄을 덮지 않게.
                guard !Task.isCancelled else { return }
                line = (product.id, text)
            }
    }

    private static func text(for product: Product) async -> String {
        guard let subscription = product.subscription else { return once(product.displayPrice) }
        var price = product.displayPrice
        var period = subscription.subscriptionPeriod
        if await subscription.isEligibleForIntroOffer, let offer = subscription.introductoryOffer {
            // 무료 체험이면 지금 낼 값이 0 으로 나온다.
            price = offer.displayPrice
            period = offer.period
        }
        return renewing(now: price, next: nextPayment(after: .now, unit: period.unit, value: period.value),
                        regular: product.displayPrice)
    }

    // MARK: 문구 (시험이 본다)

    static func once(_ price: String) -> String {
        String(localized: "지금 \(price) 한 번만 내요. 다음 결제는 없어요.")
    }

    static func renewing(now: String, next: Date, regular: String) -> String {
        let day = next.formatted(date: .long, time: .omitted)
        return String(localized: "지금 \(now), 다음 결제는 \(day)에 \(regular). 언제든 해지할 수 있어요.")
    }

    static func nextPayment(after date: Date, unit: Product.SubscriptionPeriod.Unit, value: Int,
                            calendar: Calendar = .current) -> Date {
        let component: Calendar.Component = switch unit {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        @unknown default: .month
        }
        return calendar.date(byAdding: component, value: value, to: date) ?? date
    }
}
