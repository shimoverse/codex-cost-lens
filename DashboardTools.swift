import SwiftUI

enum DashboardTool: String, CaseIterable, Identifiable {
    case pricing, comparison, activity

    var id: Self { self }

    var title: String {
        switch self {
        case .pricing: "Models and pricing"
        case .comparison: "Compare API costs"
        case .activity: "Account activity"
        }
    }

    var symbol: String {
        switch self {
        case .pricing: "list.bullet.rectangle"
        case .comparison: "arrow.left.arrow.right"
        case .activity: "chart.bar.xaxis"
        }
    }

    var feature: ProductAnalytics.Feature {
        switch self {
        case .pricing: .pricing
        case .comparison: .comparison
        case .activity: .accountActivity
        }
    }
}

struct DashboardTools: View {
    @ObservedObject var meter: Meter
    let period: Period
    let tool: DashboardTool
    var selection: MenuPeriod? = nil
    let comparison: ComparisonSession
    @Binding var byEffort: Bool

    var body: some View {
        ScrollView {
            Group {
                switch tool {
                case .pricing:
                    PricingDetails(period: period, monthlyFee: selection?.isCycle == true ? meter.plan?.price : nil,
                                   byEffort: $byEffort)
                case .comparison:
                    ComparisonView(period: period, mode: meter.mode, session: comparison)
                case .activity:
                    #if RENDER
                    ActivityDetails(meter: meter, period: period, now: meter.snapshot?.date ?? Date())
                    #else
                    ActivityDetails(meter: meter, period: period, now: Date())
                    #endif
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Cancel any in-flight export when the tool, account or date range changes.
        .id(ComparisonScope(period: period, account: meter.account?.syncID))
        .onAppear {
            ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: tool.feature)
        }
        .onChange(of: byEffort) {
            if byEffort { ProductAnalytics.shared.track(.featureOpened, mode: meter.mode, feature: .effort) }
        }
    }
}
