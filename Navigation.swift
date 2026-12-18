import Foundation

enum WorkTab: Hashable { case projects, chats }

struct WorkNavigation: Equatable {
    var tab: WorkTab = .projects
    var projectID: String?
    var query = ""
    var recent = false
    var expanded = false
    var scrollID: String?
    var returnFocus: String?
    private var projectQuery = ""
    private var projectScroll: String?

    mutating func switchTab(_ next: WorkTab) {
        guard tab != next else { return }
        let wasExpanded = expanded
        self = WorkNavigation()
        tab = next
        expanded = wasExpanded
    }

    mutating func openProject(_ id: String) {
        projectQuery = query
        projectScroll = scrollID
        projectID = id
        returnFocus = nil
        query = ""
        scrollID = nil
        recent = false
    }

    mutating func leaveProject() {
        returnFocus = projectID
        projectID = nil
        query = projectQuery
        scrollID = projectScroll
        recent = false
    }
}

// Only the current page is rendered. Back never commits an unfinished form.
struct PanelNavigation: Equatable {
    enum Page: Equatable {
        case overview, welcome, sync, plan, comparison, pricing, activity, privacy, work
    }

    private(set) var page: Page
    private var planParent: Page = .overview
    var selected: MenuPeriod?
    var work = WorkNavigation()

    init(_ page: Page = .overview, selected: MenuPeriod? = nil) {
        self.page = page
        self.selected = selected
    }

    mutating func open(_ next: Page) {
        guard next != page else { return }
        if next == .plan { planParent = page }
        page = next
    }

    mutating func back() {
        if page == .work {
            if work.projectID != nil { work.leaveProject(); return }
            work = WorkNavigation()
        }
        page = page == .plan ? planParent : .overview
        planParent = .overview
    }

    mutating func escape() {
        if page == .work && !work.query.isEmpty {
            work.query = ""
            work.scrollID = nil
        } else { back() }
    }

    mutating func finishPlan() {
        back()
        if page == .welcome { page = .overview }
    }
}

extension PanelNavigation {
    // Align the top to the menu bar and grow down. Tall pages scroll instead
    // of pushing Back or Save past the edge of the display.
    static func frame(height: CGFloat, width: CGFloat, area: CGRect, anchor: CGRect?) -> CGRect {
        let bounds = area.insetBy(dx: 8, dy: 8)
        let size = CGSize(width: min(width, bounds.width), height: min(height, bounds.height))
        let center = anchor?.midX ?? bounds.midX
        let left = min(max(bounds.minX, floor(center - size.width / 2)), bounds.maxX - size.width)
        return CGRect(x: left, y: bounds.maxY - size.height, width: size.width, height: size.height)
    }
}
