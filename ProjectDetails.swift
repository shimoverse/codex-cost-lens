import SwiftUI

struct ProjectDetails: View {
    let period: Period
    @Binding var path: PanelNavigation
    @FocusState private var focusedProject: String?
    @FocusState private var searching: Bool

    private var term: String { path.work.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func count(_ n: Int, _ unit: String, exact: Bool = false) -> String {
        (exact ? n.formatted() : compactCount(n)) + " " + unit + (n == 1 ? "" : "s")
    }

    private func amount(_ value: Double, estimated: Bool = false) -> some View {
        let full = (estimated ? "About " : "") + exactUSD(value, detailed: true)
        return Text(estimateUSD(value, modeled: estimated)).monospacedDigit().lineLimit(1)
            .minimumScaleFactor(0.7).layoutPriority(1).help(estimateHelp(full)).accessibilityLabel(full)
    }

    private func explanation(_ work: WorkBreakdown) -> some View {
        let other = period.requests > work.requests
        return VStack(alignment: .leading, spacing: 5) {
            if work.requests > 0 {
                HStack { Text("Chats on this Mac"); Spacer(); amount(work.total) }
            }
            if other {
                HStack { Text("Other recorded requests"); Spacer(); amount(max(0, period.total - work.total)) }
            }
            if let history = period.history {
                HStack { Text("Estimated account history"); Spacer(); amount(history.cost, estimated: true) }
            }
            if other {
                Text("Other requests have no matching chat on this Mac.").foregroundStyle(.secondary)
            }
            if period.history != nil {
                Text("Account history provides daily totals only.").foregroundStyle(.secondary)
            }
        }.font(.callout).padding(12)
            .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
    }

    private func heading(_ work: WorkBreakdown, project: WorkProject?) -> some View {
        let chats = project?.chats.count ?? work.chats.count
        let requests = project?.requests ?? work.requests
        let title = project?.name ?? "Local chat costs"
        func detail(_ exact: Bool) -> String {
            "At API rates · This Mac · " + count(chats, "chat", exact: exact) + " · " +
                count(requests, "request", exact: exact)
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(1).help(title)
                Spacer()
                amount(project?.total ?? work.total).font(.system(size: 20, weight: .semibold))
            }
            Text(detail(false)).font(.callout).foregroundStyle(.secondary)
                .help(detail(true)).accessibilityLabel(detail(true))
            if project == nil && (period.requests > requests || period.history != nil) {
                Button { path.work.expanded.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: path.work.expanded ? "chevron.down" : "chevron.right")
                            .font(.caption).frame(width: 11).accessibilityHidden(true)
                        Text("How this fits into " + period.estimateLabel)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(accent)
                    .accessibilityValue(path.work.expanded ? "Expanded" : "Collapsed")
                    .help(period.estimateDescription)
                if path.work.expanded { explanation(work) }
            }
        }
    }

    private func search(projects: Bool) -> some View {
        let placeholder = projects ? "Find a project" :
            (path.work.projectID == nil ? "Find a chat, project or date" : "Find a chat or date")
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(placeholder, text: Binding(get: { path.work.query }, set: {
                    path.work.query = $0
                    path.work.scrollID = nil
                })).textFieldStyle(.plain).autocorrectionDisabled().focused($searching)
                if !path.work.query.isEmpty {
                    Button {
                        path.work.query = ""
                        path.work.scrollID = nil
                        searching = true
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 8).frame(height: 28)
                .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? accent : Color.secondary.opacity(0.35),
                                                                  lineWidth: searching ? 2 : 1)
                }
            if !projects {
                Picker("Sort chats", selection: Binding(get: { path.work.recent }, set: {
                    path.work.recent = $0
                    path.work.scrollID = nil
                })) {
                    Text("Highest cost").tag(false)
                    Text("Most recent").tag(true)
                }.labelsHidden().pickerStyle(.menu).fixedSize().controlSize(.small)
            }
        }
    }

    private func row(_ name: String, detail: String, requests: Int, total: Double, project: Bool) -> some View {
        let full = [name, detail, count(requests, "request", exact: true), exactUSD(total, detailed: true)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Image(systemName: project ? "folder" : "bubble.left").foregroundStyle(accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium)
                Text((detail.isEmpty ? "" : detail + " · ") + count(requests, "request"))
                    .font(.callout).foregroundStyle(.secondary).truncationMode(.middle)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(usd(total)).fontWeight(.semibold).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.7).layoutPriority(1)
            if project { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
        }.padding(.horizontal, 2).frame(height: 52).contentShape(Rectangle())
            .accessibilityElement(children: .ignore).accessibilityLabel(full).help(estimateHelp(full))
    }

    @ViewBuilder private func results<Item: Identifiable, Cell: View>(
        _ items: [Item], cost: KeyPath<Item, Double>, @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View where Item.ID == String {
        if items.isEmpty {
            Text("No matches. Try a different search.").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 52)
        } else {
            if !term.isEmpty {
                let subtotal = items.reduce(0) { $0 + $1[keyPath: cost] }
                HStack(spacing: 5) {
                    Text(items.count == 1 ? "1 match" : compactCount(items.count) + " matches")
                        .accessibilityLabel(items.count == 1 ? "1 match" : items.count.formatted() + " matches")
                    Text("·")
                    amount(subtotal)
                }.font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        cell(item).overlay(alignment: .bottom) {
                            if item.id != items.last?.id { Divider() }
                        }
                    }
                }.scrollTargetLayout().padding(.trailing, items.count > 5 ? 8 : 0)
            }.frame(height: CGFloat(min(items.count, 5)) * 52)
                .scrollBounceBehavior(.basedOnSize).scrollPosition(id: $path.work.scrollID, anchor: .top)
        }
    }

    private func projects(_ all: [WorkProject]) -> some View {
        let query = term
        let matches = query.isEmpty ? all : all.filter { $0.name.localizedStandardContains(query) }
        return results(matches, cost: \.total) { project in
            Button { path.work.openProject(project.id) } label: {
                row(project.name, detail: count(project.chats.count, "chat"), requests: project.requests,
                    total: project.total, project: true)
            }.buttonStyle(.plain).focused($focusedProject, equals: project.id)
                .overlay {
                    if focusedProject == project.id {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(accent, lineWidth: 2)
                    }
                }
        }
    }

    private func chats(_ all: [WorkChat], includeProject: Bool) -> some View {
        let query = term
        var matches = query.isEmpty ? all : all.filter {
            $0.name.localizedStandardContains(query) || $0.dateLabel.localizedStandardContains(query)
                || (includeProject && $0.projectName.localizedStandardContains(query))
        }
        if path.work.recent { matches.sort { $0.last > $1.last } }
        return results(matches, cost: \.total) { chat in
            let detail = [includeProject ? chat.projectName : "", chat.hasTitle ? chat.dateLabel : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            row(chat.name, detail: detail, requests: chat.requests, total: chat.total, project: false)
        }
    }

    var body: some View {
        let work = period.work
        VStack(alignment: .leading, spacing: 10) {
            if !period.hasEstimate {
                Text("No estimate for these dates.").foregroundStyle(.secondary)
            } else if work.chats.isEmpty {
                Text("No matching chats for these dates").font(.headline)
                explanation(work)
            } else if let id = path.work.projectID {
                if let project = work.projects.first(where: { $0.id == id }) {
                    heading(work, project: project)
                    search(projects: false)
                    chats(project.chats, includeProject: false)
                } else {
                    Text("This project has no chats for these dates.").foregroundStyle(.secondary)
                }
            } else {
                heading(work, project: nil)
                Picker("Group local chats", selection: Binding(get: { path.work.tab }, set: {
                    path.work.switchTab($0)
                })) {
                    Text("Projects").tag(WorkTab.projects)
                    Text("Chats").tag(WorkTab.chats)
                }.labelsHidden().pickerStyle(.segmented)
                search(projects: path.work.tab == .projects)
                if path.work.tab == .projects { projects(work.projects) }
                else { chats(work.chats, includeProject: true) }
            }
        }.fixedSize(horizontal: false, vertical: true)
            .onChange(of: path.work.returnFocus, initial: true) { _, id in
                if let id {
                    focusedProject = id
                    path.work.returnFocus = nil
                }
            }
    }
}
