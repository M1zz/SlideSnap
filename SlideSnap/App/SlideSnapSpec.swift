//
//  SlideSnapSpec.swift
//  SlideSnap
//
//  LeeoKit 계약(LeeoAppSpec) 준수 — 이 앱의 공통 기능 설정값 단일 소스.
//  피드백 시스템 구현은 전부 LeeoKit에 있고, 앱은 이 설정만 제공한다.
//
//  ⚠️ feedback의 컨테이너/레코드 타입/구독 ID는 CloudKit Dashboard·기존 사용자
//  기기와의 계약이다 — 변경 금지.
//

import Foundation
import LeeoKit
import SlideSnapModels

enum SlideSnapSpec: LeeoAppSpec {
    static let appName = "장표스냅"
    static let developerEmail = AppInfo.developerEmail

    /// SlideSnap.entitlements의 iCloud 컨테이너와 동일해야 한다.
    /// 공용 피드백 허브(FeedbackHub)로 수집 — appIdentifier로 앱을 구분한다.
    static let feedback = LeeoFeedbackConfig(
        containerIdentifier: "iCloud.com.Ysoup.FeedbackHub",
        appIdentifier: "com.leeo.slidesnap"
    )

    /// 정책 링크 — APPSTORE.md 의 지원 URL · 개인정보 처리방침 URL 과 같은 주소.
    static let legal = LeeoLegalConfig(
        privacyURL: URL(string: "https://m1zz.github.io/SlideSnap/privacy.html")!,
        supportURL: URL(string: "https://m1zz.github.io/SlideSnap/")!,
        marketingURL: URL(string: "https://m1zz.github.io/SlideSnap/")!
    )

    /// 베타 테스터 모집 — 의견을 보냈거나 10번 넘게 연 사람에게만 제안 창(한 번)과 설정의 줄이 보인다.
    /// 링크는 App Store Connect > TestFlight > 외부 그룹 "테스터" 의 공개 링크(최대 20명)다.
    static let beta: LeeoBetaConfig? = LeeoBetaConfig(
        testFlightURL: URL(string: "https://testflight.apple.com/join/F9H97tN2")!)

    /// 페이월 퍼널(노출 · 게이트 · 구매 시도 · 완료 · 복원)을 FeedbackHub 사용 통계로 보낸다.
    /// 이것이 없으면 LeeoKit 의 기본 기록처가 아무 데도 보내지 않는 것(`LeeoNoopAnalytics`)이라,
    /// 페이월이 `paywallShown` 을 부르고 있어도 허브에는 한 건도 오지 않았다. 사용 통계(`LeeoUsageReporter`)와
    /// 같은 길로 간다 — 이벤트 이름만 올라가고 발표 내용은 나가지 않는다.
    static let analytics: any LeeoAnalytics = LeeoUsageAnalytics(spec: SlideSnapSpec.self)

    /// 수익모델 — 무료로 찍고 펴고 묶다가, 한 학기를 통째로 담으면 Plus, 그때 한 말까지 담으면 Pro.
    /// 칸마다 주 · 월 · 연 구독과 평생. 무엇이 어느 칸인지는 `ProFeature.tier` 한 곳에 있다 (→ Plan.swift).
    /// 1.0.11 까지는 유료 다운로드 앱이었고, 그때 산 사람은 Pro 평생이다 (→ PaidDownloadBuyer).
    static let monetization = LeeoMonetization.freemiumSubscription(
        LeeoSubscriptionConfig(
            productIDs: ProProduct.all,
            // 자체 약관이 없으므로 애플 표준 사용권 계약(EULA)을 건다. 구독을 파는 앱의 심사 필수 항목이다.
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            entitlementIDs: Set(ProProduct.tierByProduct.keys),
            gate: LeeoGatePolicy(
                freeLimits: [Gate.presentations: FreeLimit.presentations],
                proOnly: Set(ProFeature.allCases.map(\.rawValue)).subtracting([ProFeature.unlimitedPresentations.rawValue])),
            gift: gift,
            moreGifts: moreGifts,
            // 개발자 응원 팁. ⚠️ 기능을 여는 상품이 아니다 — productIDs · entitlementIDs 에 넣지 않는다.
            tipJar: LeeoTipJarConfig(productIDs: ProProduct.tips)))

    /// Pro 선물하기 — **App Store 오퍼 코드로만.** 보내는 사람이 소모성 선물 상품을 사면 허브 공개 DB 의
    /// 오퍼 코드 묶음에서 한 장을 가져와 App Store 사용 링크로 보낸다. 받는 사람은 링크를 누르고 "사용" 한 번 —
    /// Pro 평생을 여는 것은 App Store 다(지침 3.1.1).
    /// ⚠️ 앱이 만든 코드로 칸을 여는 길은 만들지 않는다(클립키보드 · 두번알림이 그 길로 거절됐다).
    /// ⚠️ 선물 상품은 `productIDs` · `entitlementIDs` 에 넣지 않는다. 넣으면 선물을 산 사람이 Pro 가 된다.
    /// ⚠️ 묶음은 FeedbackHub ▸ 인앱 구입 ▸ 선물 코드 묶음에서 채운다. 비어 있으면 산 사람이 "준비 중" 에서 기다린다.
    static let gift = LeeoGiftConfig(
        productID: ProProduct.giftPro,
        grantsProductID: ProProduct.proLifetime,
        containerIdentifier: feedback.containerIdentifier,
        sellsGifts: true
    )

    /// Plus 도 선물한다. 받는 사람에게 Plus 평생이 오퍼 코드로 열린다. 묶음은 Pro 와 따로다(`poolKey`).
    static let moreGifts = [LeeoGiftConfig(
        productID: ProProduct.giftPlus,
        grantsProductID: ProProduct.plusLifetime,
        containerIdentifier: feedback.containerIdentifier,
        sellsGifts: true,
        tierName: "Plus",
        poolKey: ProProduct.giftPlusPoolKey
    )] + subscriptionGifts

    /// 구독 선물 — 칸(Plus · Pro) × 기간(1개월 · 1년). 받는 사람에게 그 구독의 무료 기간이 오퍼 코드로 열린다.
    static let subscriptionGifts = [
        (ProProduct.giftPlusMonthly, ProProduct.plusMonthly, "Plus", LeeoGiftTerm.month),
        (ProProduct.giftPlusYearly, ProProduct.plusYearly, "Plus", .year),
        (ProProduct.giftProMonthly, ProProduct.proMonthly, "Pro", .month),
        (ProProduct.giftProYearly, ProProduct.proYearly, "Pro", .year),
    ].map { gift, grants, tier, term in
        LeeoGiftConfig(productID: gift, grantsProductID: grants,
                       containerIdentifier: feedback.containerIdentifier,
                       sellsGifts: true, tierName: tier, term: term)
    }

    /// 게이트 열쇠말 (무료 한도).
    enum Gate {
        static let presentations = "presentations"
    }

    /// 내 데이터는 어디에 (설정 ▸ 데이터와 도움말). 글자 인식 · 받아쓰기 · 요약이 모두 기기 안이라 인터넷 없이 된다.
    /// ⚠️ 개발자에게 새로 무언가를 보내게 되면 LeeoImprovementData 스위치를 지나게 하고 여기 말과 맞춘다.
    static var dataPromise: LeeoDataPromise {
        LeeoDataPromise(onDevice: [String(localized: "장표 · 녹음 · 받아쓴 글 · 요약 · 메모")],
                        inICloud: [String(localized: "발표 동기화 (켰을 때)")],
                        worksOffline: true)
    }

    /// 금고가 위젯과 함께 쓰는 공유 컨테이너도 백업한다.
    static let appGroups = ["group.com.leeo.slidesnap"]

    /// App Store 앱 ID — 리뷰 링크 · 친구에게 소개하기에 쓴다.
    static var appStoreID: String? { "6790835318" }
}

// MARK: - 팁 (개발자 응원하기)

/// 팁은 결제 리스너를 함께 쓰려고 LeeoStore 안에 둔다(→ PurchaseManager). 소모성 셋, 작은 것부터.
/// ⚠️ 기능을 여는 상품이 아니다. 응원 부탁은 이미 Pro 를 가진 사람에게만 한다(→ PresentationDetailView).
@MainActor
enum SlideSnapTip {
    static var tipJar: LeeoTipJar { PurchaseManager.shared.tipJar }
}

/// 팁을 부탁할 만한 순간 — 지금까지 담은 장표 수. 큰 것부터.
enum SlideSnapTipMoments {
    static let slides = [1000, 300, 100]

    static func reached(slideCount n: Int) -> [LeeoTipMoment] {
        slides.filter { n >= $0 }.map { threshold in
            LeeoTipMoment(id: "slides.\(threshold)",
                          message: String(localized: "지금까지 장표 \(n)장을 담았어요",
                                          comment: "Tip ask card: how many presentation slides the person has captured so far"))
        }
    }

    static func reachedNow(in presentations: [Presentation]) -> [LeeoTipMoment] {
        reached(slideCount: presentations.reduce(0) { $0 + $1.slides.count })
    }
}

/// 앱 전역에서 쓰는 상수 (기존 FeedbackService.swift에서 이동).
enum AppInfo {
    /// 피드백 이메일 폴백 수신 주소.
    static let developerEmail = "leeo@kakao.com"
}

// MARK: - 사용 기록

/// 허브로 가는 사용 기록 두 가지 — 설치 스냅샷과 주요 행동. 이름과 숫자만 가고 발표 내용은 나가지 않는다.
@MainActor
enum UsageLog {
    /// 발표 수 · 장표 수를 담은 설치 스냅샷. 예시 발표는 세지 않는다.
    /// - Parameter now: 방금 찍었거나 가져왔으면 true — 주기를 기다리지 않고 바로 보낸다.
    ///   앱을 열 때만 보내면, 한 번 열어 찍고 다시 열지 않은 사람이 늘 0장으로 남는다.
    static func snapshot(_ store: Store, now: Bool = false) {
        let own = store.ownPresentations
        let metrics = ["presentations": Double(own.count),
                       "slides": Double(own.reduce(0) { $0 + $1.slides.count })]
        let reporter = LeeoUsageReporter(spec: SlideSnapSpec.self)
        if now {
            Task { await reporter.report(metrics: metrics, minInterval: 0) }
        } else {
            reporter.reportInBackground(metrics: metrics)
        }
    }

    /// 주요 행동 한 건 — "capture"(카메라로 찍고 나옴) · "photo_import" · "share_import".
    static func event(_ name: String) {
        LeeoUsageReporter(spec: SlideSnapSpec.self).logEventInBackground(name)
    }
}
