import Foundation

extension SyncBatch {
    // Attach local names only after the final set of bills has been selected.
    static func combined(_ batches: [Self], local: Snapshot, scope: String, device: UUID) throws -> Snapshot {
        // Keep this Mac's local report visible even when its sharing switch is off.
        var result = try combined(batches, now: Date(), weekly: local.weekly,
                                  localOpenClaw: (device, local.openClaw))
        result.chatLabels = result.matchingLocalChats(from: local, scope: scope)
        // These annotations never enter SyncBatch. Both sync modes show only
        // this Mac's prompts and answers for the verified account and workspace.
        result.messages = local.messages.filter { $0.owner == scope && $0.date <= local.date }
        return result
    }
}

extension Snapshot {
    // Both sync modes strip ownership and local names before merging. Only
    // restore a name for a unique local record in the verified workspace.
    // Keep all prices, dates and merged service tiers from the combined view.
    func matchingLocalChats(from local: Snapshot, scope: String) -> [Event: ChatLabel] {
        guard !scope.isEmpty, !local.chatLabels.isEmpty, !events.isEmpty else { return [:] }
        enum Match { case one(Int), ambiguous }
        var byID = [Substring: Match]()
        for (index, event) in local.events.enumerated() {
            guard !event.hermes, event.owner == scope, event.date <= local.date,
                  event.identity.utf8.count == 64,
                  event.identity.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { continue }
            // Legacy localIdentity is only for deduplicating local copies.
            let id = event.identity.prefix(32)
            byID[id] = byID[id] == nil ? .one(index) : .ambiguous
        }

        var labels = [Event: ChatLabel]()
        for event in events where !event.hermes && event.owner == nil && event.date <= date {
            guard case let .one(index)? = byID[event.identity[...]] else { continue }
            let source = local.events[index]
            guard source.model == event.model, source.counts.normalized == event.counts.normalized,
                  (source.date.timeIntervalSince1970 * 1000).rounded() == (event.date.timeIntervalSince1970 * 1000).rounded(),
                  let label = local.chatLabels[source.billingKey] else { continue }
            labels[event.billingKey] = label
        }
        return labels
    }
}
