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
    @FocusState private var editing: String?

    private var chat: Bool { session.chat }
    private var draft: Binding<ComparisonDraft> { chat ? $session.text : $session.recorded }

    private func amount(_ value: Double) -> String {
        usd(value, detailed: value < 1)
    }

    private func price(_ title: String, _ value: Double?) -> some View {
        let detail = value.map { estimateHelp(exactUSD($0, detailed: true)) } ?? "No estimate"
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout.weight(.medium))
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
                price("Standard", quote?.standard)
                Divider().frame(height: 37)
                price("Fast", quote?.fast)
            }
            if case .failure(let issue) = result {
                Text(issue.rawValue).font(.callout).foregroundStyle(.primary)
            } else if let quote {
                let fee = amount(quote.extras)
                Text(quote.extras > 0 ? "Both include \(fee) in extras." : "Compare the same work at each speed.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(chat ? "Enter tokens or open a ChatGPT export." : "Enter quantities below for an estimate.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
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
                    Text($0).tag($0)
                }
            }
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
            Text("Visible text at short-context rates with fresh input.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func recordedWork(_ quote: ComparisonQuote?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if period.available {
                if quote?.needsRecordedTotal(period) ?? true {
                    let exact = estimateHelp(exactUSD(period.total, detailed: true))
                    HStack {
                        Text("Recorded model estimate").font(.headline)
                        Spacer()
                        Text(amount(period.total)).fontWeight(.medium).monospacedDigit()
                            .help(exact).accessibilityLabel(exact)
                    }
                }
                let unit = period.requests == 1 ? " request" : " requests"
                let fast = period.confirmedFast > 0 ? " · \(compactCount(period.confirmedFast)) Fast" : ""
                Text(compactCount(period.requests) + unit + fast).font(.callout).foregroundStyle(.secondary)
                let increase = period.fastTotal - period.standardTotal
                if let quote, increase > 0 {
                    Text(quote.doublesModelCost ? "Fast doubles the model cost."
                         : "Fast costs about \(amount(increase)) more than Standard.")
                        .font(.callout)
                }
            } else {
                Text("Enter extras below or try Chat text.").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var extras: some View {
        let searches = Binding<String>(
            get: { draft.wrappedValue.searches ?? (chat ? "" : String(period.searchCount)) },
            set: { draft.wrappedValue.searches = $0 })
        return VStack(alignment: .leading, spacing: 10) {
            Text("Extras").font(.headline)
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

    var body: some View {
        let result = draft.wrappedValue.quote(recorded: chat ? nil : period)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Picker("Compare costs for", selection: $session.chat) {
                    Text("Recorded work").tag(false)
                    Text("Chat text").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 320)
                    .onChange(of: chat) {
                        editing = nil
                        session.importSession = UUID()
                        if chat { ProductAnalytics.shared.track(.featureOpened, mode: mode, feature: .chatText) }
                    }
                Spacer()
                Button("Reset") {
                    editing = nil
                    session.importSession = UUID()
                    draft.wrappedValue = ComparisonDraft()
                }.controlSize(.small).disabled(draft.wrappedValue == ComparisonDraft())
                    .accessibilityLabel("Reset this comparison")
            }
            comparison(result)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 325), spacing: 24, alignment: .topLeading)], spacing: 18) {
                if chat { chatText }
                else { recordedWork(try? result.get()) }
                extras
            }
            Text(!chat && period.history != nil
                 ? "Recorded requests only. Account history estimates stay separate."
                 : "Your tracked estimate stays the same as you compare.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
