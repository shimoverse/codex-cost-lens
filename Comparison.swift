import SwiftUI

// Ephemeral per dashboard window. A sidebar visit keeps both drafts.
@MainActor final class ComparisonSession: ObservableObject {
    @Published var chat: Bool
    @Published var recorded = ComparisonDraft()
    @Published var text = ComparisonDraft()
    @Published var importSession = UUID()

    init(chat: Bool = false) { self.chat = chat }

    func reset() {
        importSession = UUID()
        chat = false
        recorded = ComparisonDraft()
        text = ComparisonDraft()
    }
}

struct ComparisonView: View {
    let period: Period
    let mode: ProductAnalytics.Mode
    @ObservedObject var session: ComparisonSession
    @State private var extrasExpanded = false
    @FocusState private var editing: String?

    private var chat: Bool { session.chat }
    private var draft: Binding<ComparisonDraft> { chat ? $session.text : $session.recorded }

    private func amount(_ value: Double) -> String {
        usd(value, detailed: value < 1)
    }

    private func price(_ title: String, symbol: String, _ value: Double?) -> some View {
        let detail = value.map { estimateHelp(exactUSD($0, detailed: true)) } ?? "No estimate"
        return VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: symbol).font(.callout.weight(.medium))
            Text(value.map(amount) ?? "—")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(accent).monospacedDigit().lineLimit(1).minimumScaleFactor(0.64)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + ", " + detail).help(detail)
    }

    private func comparison(_ result: Result<ComparisonQuote, ComparisonDraft.Issue>) -> some View {
        let quote = (try? result.get()).flatMap { $0.standard > 0 ? $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                price("Standard", symbol: "gauge.with.needle", quote?.standard)
                Divider().frame(height: 37)
                price("Fast", symbol: "bolt.fill", quote?.fast)
            }
            if case .failure(let issue) = result {
                Label(issue.rawValue, systemImage: "exclamationmark.circle").font(.callout)
            } else if let quote {
                let increase = quote.fastModel - quote.standardModel
                if increase > 0 {
                    Text("Fast costs \(amount(increase)) more.").font(.callout)
                        .help(quote.doublesModelCost ? "Fast doubles the model cost." : exactUSD(increase, detailed: true))
                } else if quote.standardModel == 0 {
                    Text("Only extras are included.").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text(chat ? "Enter tokens or open a ChatGPT export." : "No model costs for these dates. Add extras or try Chat text.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            .help("Comparisons don’t change your tracked estimate.")
    }

    private func number(_ title: String, _ binding: Binding<String>) -> some View {
        TextField(title, text: binding, prompt: Text("0"))
            .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
            .monospacedDigit().frame(minWidth: 100, idealWidth: 112, maxWidth: 140).focused($editing, equals: title)
            .accessibilityLabel(title)
    }

    private func manual(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: {
            session.importSession = UUID()
            binding.wrappedValue = $0
        })
    }

    private func extra(_ name: String, _ hint: String, _ binding: Binding<String>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.weight(.medium))
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            number(name, binding).accessibilityHint(hint)
        }
    }

    private var chatText: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Price as", selection: $session.text.model) {
                ForEach(prices.keys.filter { fastPrices[$0] != nil }.sorted().reversed(), id: \.self) {
                    Text(modelTitle($0)).tag($0)
                }
            }.help(session.text.model + " · Visible text at short-context rates with fresh input.")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                GridRow {
                    Text("Prompt tokens")
                    Spacer()
                    number("Prompt tokens", manual($session.text.input))
                }
                GridRow {
                    Text("Reply tokens")
                    Spacer()
                    number("Reply tokens", manual($session.text.output))
                }
            }
            let attempt = session.importSession
            ExportButton(period: period) { values in
                guard attempt == session.importSession else { return }
                editing = nil
                session.text.input = String(values.input)
                session.text.output = String(values.output)
            }.id(attempt)
        }
    }

    private func modelRequests(_ quote: ComparisonQuote?) -> some View {
        HStack {
            let unit = period.requests == 1 ? " request" : " requests"
            let fast = period.confirmedFast > 0 ? " · \(compactCount(period.confirmedFast)) Fast" : ""
            let scope = period.history == nil ? "" : " with known models"
            Text(compactCount(period.requests) + unit + scope + fast).foregroundStyle(.secondary)
                .help("Only requests with model details can be compared at both speeds.")
            Spacer()
            if quote?.needsRecordedTotal(period) ?? true {
                let exact = estimateHelp(exactUSD(period.total, detailed: true))
                Text("Model estimate").foregroundStyle(.secondary)
                Text(amount(period.total)).fontWeight(.medium).monospacedDigit()
                    .help(exact).accessibilityLabel(exact)
            }
        }.font(.callout)
    }

    private var extraFields: some View {
        let searches = Binding<String>(
            get: { draft.wrappedValue.searches ?? (chat ? "" : String(period.searchCount)) },
            set: { draft.wrappedValue.searches = $0 })
        return VStack(alignment: .leading, spacing: 10) {
            let detected = chat || period.searchCount == 0 ? "" : " · \(compactCount(period.searchCount)) detected"
            extra("Web searches", "\(usd(ComparisonRates.search)) per call" + detected, searches)
            extra("Active voice minutes", "GPT-Live-1.1 · \(usd(ComparisonRates.voiceMinute)) / min", draft.minutes)
            extra("Image output tokens", "GPT-Image-2.6 · \(usd(ComparisonRates.imageToken * 1000)) / 1K", draft.imageTokens)
            if !chat, period.imageCount > 0 {
                Text("Generations detected · \(compactCount(period.imageCount))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func extras(_ result: Result<ComparisonQuote, ComparisonDraft.Issue>) -> some View {
        let invalid: Bool
        switch result {
        case .failure(.searches), .failure(.minutes), .failure(.image): invalid = true
        default: invalid = false
        }
        return DisclosureGroup(isExpanded: $extrasExpanded) {
            extraFields.padding(.top, 8)
        } label: {
            HStack {
                Label("Extras", systemImage: "slider.horizontal.3").fontWeight(.medium)
                Spacer()
                if invalid {
                    Label("Check entries", systemImage: "exclamationmark.circle").font(.callout)
                } else if let quote = try? result.get(), quote.extras > 0 {
                    Text("\(amount(quote.extras)) in both totals").monospacedDigit().font(.callout)
                } else {
                    Text("Web searches, voice and images").font(.callout).foregroundStyle(.secondary)
                }
            }
        }.padding(12).background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            .onChange(of: invalid, initial: true) {
                if invalid { extrasExpanded = true }
            }
    }

    var body: some View {
        let result = draft.wrappedValue.quote(recorded: chat ? nil : period)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("Compare costs for", selection: $session.chat) {
                    Text("Model requests").tag(false)
                    Text("Chat text").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .onChange(of: chat) {
                        editing = nil
                        session.importSession = UUID()
                        if chat { ProductAnalytics.shared.track(.featureOpened, mode: mode, feature: .chatText) }
                    }
                Spacer()
                Button("Reset") {
                    editing = nil
                    extrasExpanded = false
                    session.importSession = UUID()
                    draft.wrappedValue = ComparisonDraft()
                }.controlSize(.small).disabled(draft.wrappedValue == ComparisonDraft())
                    .accessibilityLabel("Reset this comparison")
            }
            comparison(result)
            if chat { chatText }
            else if period.available { modelRequests(try? result.get()) }
            extras(result).disclosureGroupStyle(DashboardDisclosureStyle())
        }
    }
}
