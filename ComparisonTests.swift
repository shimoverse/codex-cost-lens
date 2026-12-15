import Foundation

func comparisonTests() throws {
    let us = Locale(identifier: "en_US")
    let now = Date()
    var period = Period(from: now, to: now.addingTimeInterval(60))
    period.requests = 1
    period.standardTotal = 0.0664
    period.fastTotal = 0.1328
    period.total = 0.1328
    period.confirmedFast = 1
    period.searchCount = 2
    period.imageCount = 12 // A count alone cannot establish image output tokens.
    func expect(_ actual: Double, _ expected: Double) {
        precondition(abs(actual - expected) < 1e-10, "Expected \(expected), got \(actual)")
    }
    func invalid(_ sample: ComparisonDraft, _ issue: ComparisonDraft.Issue) {
        guard case .failure(let reason) = sample.quote(recorded: nil, locale: us), reason == issue else {
            preconditionFailure("Expected \(issue)")
        }
    }

    var draft = ComparisonDraft()
    var result = try draft.quote(recorded: period, locale: us).get()
    expect(result.standard, 0.0864)
    expect(result.fast, 0.1528)
    precondition(result.doublesModelCost && result.needsRecordedTotal(period))
    let bare = try ComparisonDraft(searches: "0").quote(recorded: period).get()
    precondition(!bare.needsRecordedTotal(period)) // Only Fast
    var sample = period
    sample.confirmedFast = 0
    sample.total = sample.standardTotal
    precondition(!bare.needsRecordedTotal(sample)) // Only Standard
    sample.requests = 2
    sample.confirmedFast = 1
    sample.total = (sample.standardTotal + sample.fastTotal) / 2
    precondition(bare.needsRecordedTotal(sample)) // Both speeds
    precondition(!ComparisonQuote(standardModel: 0, fastModel: 0, extras: 1).doublesModelCost)
    precondition(!ComparisonQuote(standardModel: 1e-8, fastModel: 1.5e-8, extras: 0).doublesModelCost)
    draft.imageTokens = "1000"
    draft.minutes = "10.5"
    result = try draft.quote(recorded: period, locale: us).get()
    expect(result.extras, 0.575)
    expect(result.fast - result.standard, 0.0664)
    draft.searches = ""
    period.searchCount = 3
    draft.minutes = "10,5"
    result = try draft.quote(recorded: period, locale: Locale(identifier: "fr_FR")).get()
    expect(result.extras, 0.555)
    precondition(period.total == 0.1328 && period.confirmedFast == 1 && period.imageCount == 12)

    draft = ComparisonDraft(input: "100", output: "200")
    result = try draft.quote(recorded: nil, locale: us).get()
    expect(result.standard, 0.0088)
    expect(result.fast, 0.0176)
    draft.model = "gpt-6.2-sol"
    draft.input = "300000"
    result = try draft.quote(recorded: nil, locale: us).get()
    expect(result.standard, 0.602) // Many small chats must not trigger a context premium.
    expect(result.fast, 1.204)
    draft.model = "unpriced"
    invalid(draft, .model)
    for bad in ["-1", "1.5", "∞", "NaN", "+1", "1e3", "1 2", "1000000000"] {
        invalid(ComparisonDraft(searches: bad), .searches)
        invalid(ComparisonDraft(imageTokens: bad), .image)
        invalid(ComparisonDraft(input: bad), .tokens)
    }
    for bad in ["-1", "1.5.2", "1,000", "NaN", "1e3", "1.345", "."] {
        invalid(ComparisonDraft(minutes: bad), .minutes)
    }
    let id = ComparisonScope(period: period, account: "a")
    precondition(id != ComparisonScope(period: period, account: "b"))
    precondition(id != ComparisonScope(period: period, account: nil))
    print("PASS • independent speed comparisons, optional extras, chat text and input validation")
}
