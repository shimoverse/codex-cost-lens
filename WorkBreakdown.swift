import Foundation

struct WorkChat: Identifiable {
    let id: String
    let name: String
    let projectName: String
    let total: Double
    let requests: Int
    let last: Date
    let dateLabel: String
    let hasTitle: Bool
    let threadID: UUID?
    let agentCount: Int
}

struct WorkProject: Identifiable {
    let id: String
    let name: String
    let total: Double
    let requests: Int
    let chats: [WorkChat]
    let folderPath: String?
}

// One pass over the same priced requests as the overview. Materialize both
// lists once per period so changing tabs and typing don't rescan the logs.
struct WorkBreakdown {
    private struct Usage {
        let label: ChatLabel
        var agents = Set<String>()
        var total = 0.0
        var requests = 0
        var last = Date.distantPast

        mutating func add(_ amount: Double, at date: Date, agentID: String?) {
            if let agentID { agents.insert(agentID) }
            requests += 1
            total += amount
            last = max(last, date)
        }
    }
    private var usage = [String: Usage]()
    private(set) var total = 0.0
    private(set) var requests = 0
    private(set) var projects = [WorkProject]()
    private(set) var chats = [WorkChat]()

    mutating func add(_ label: ChatLabel, amount: Double, at date: Date) {
        total += amount
        requests += 1
        usage[label.id, default: Usage(label: label)].add(amount, at: date, agentID: label.agentID)
    }

    mutating func finish(calendar: Calendar) {
        var formattedDates = [Date: String]()
        finish(calendar: calendar, formattedDates: &formattedDates)
    }

    mutating func finish(calendar: Calendar, formattedDates: inout [Date: String]) {
        guard !usage.isEmpty else { return }
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        format.timeZone = calendar.timeZone
        var folders = [String: String]()
        var names = [String: String]()
        var dates = [String: String]()
        for (id, entry) in usage {
            let label = entry.label
            folders[label.projectID] = label.projectName
            let date: String
            if let cached = formattedDates[entry.last] {
                date = cached
            } else {
                date = entry.last.formatted(format)
                formattedDates[entry.last] = date
            }
            dates[id] = date
            names[id] = label.title ?? "Chat from " + date
        }
        let distinctFolders = Self.distinguish(folders)
        let distinctNames = Self.distinguish(names)
        var groups = [String: [WorkChat]]()
        for (id, entry) in usage {
            let label = entry.label
            let chat = WorkChat(id: id, name: distinctNames[id]!, projectName: distinctFolders[label.projectID]!,
                                total: entry.total, requests: entry.requests, last: entry.last,
                                dateLabel: dates[id]!, hasTitle: label.title != nil,
                                threadID: label.threadID, agentCount: entry.agents.count)
            chats.append(chat)
            groups[label.projectID, default: []].append(chat)
        }
        chats.sort(by: Self.byCost)
        projects = groups.map { id, rows in
            let paths = Set(rows.map { usage[$0.id]?.label.folderPath })
            return WorkProject(id: id, name: distinctFolders[id]!, total: rows.reduce(0) { $0 + $1.total },
                               requests: rows.reduce(0) { $0 + $1.requests }, chats: rows.sorted(by: Self.byCost),
                               folderPath: paths.count == 1 ? paths.first! : nil)
        }.sorted { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
        usage.removeAll()
    }

    private static func byCost(_ a: WorkChat, _ b: WorkChat) -> Bool {
        if a.total != b.total { return a.total > b.total }
        return a.last == b.last ? a.id < b.id : a.last > b.last
    }

    // Only disambiguate visible collisions. Never expose a parent path or a raw thread ID.
    private static func distinguish(_ labels: [String: String]) -> [String: String] {
        let counts = Dictionary(grouping: labels.keys, by: { labels[$0]! })
        var result = labels
        for (name, ids) in counts where ids.count > 1 {
            for id in ids where !id.isEmpty { result[id] = name + " · " + digest(id).prefix(5) }
        }
        return result
    }
}
