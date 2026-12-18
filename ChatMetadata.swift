import Foundation
import Darwin

// Local presentation data only. Neither the billing key nor a sync record holds these fields.
struct ChatLabel: Hashable {
    let id: String
    let projectID: String
    let projectName: String
    let title: String?
}

private func displayName(_ raw: String) -> String? {
    let clean = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
        .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    return clean.isEmpty ? nil : String(clean.prefix(256))
}

private struct ProjectFolder: Hashable {
    let id: String
    let name: String

    init?(_ path: String?, owner: String?) {
        guard let path, path.hasPrefix("/"), path.utf8.count <= 4096, !path.contains("\0") else { return nil }
        // Normalize lexically. Never visit a project, resolve symlinks or look up its Git root.
        var parts = [Substring]()
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        guard let leaf = parts.last, let name = displayName(String(leaf)),
              !(parts.count == 2 && parts.first == "Users") else { return nil }
        self.name = name
        self.id = digest((owner ?? "") + "\0/" + parts.joined(separator: "/"))
    }
}

private struct ChatSession: Hashable {
    let rawID: String
    let owner: String?
    let key: String
    let parent, fork: String?
    var folder: ProjectFolder?

    init?(id: String?, owner: String?, cwd: String?, parent: String?, fork: String?) {
        func key(_ value: String?) -> String? {
            guard let value, value.utf8.count <= 512, !value.contains("\0"),
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return digest((owner ?? "") + "\0" + value)
        }
        guard let id, let scoped = key(id) else { return nil }
        self.rawID = id
        self.owner = owner
        self.key = scoped
        self.folder = ProjectFolder(cwd, owner: owner)
        // No verified account means that an agent-to-parent link cannot be trusted.
        self.parent = owner == nil ? nil : key(parent)
        self.fork = owner == nil ? nil : key(fork)
    }
}

// Cached with one rollout, including metadata for parents with no recent requests of their own.
struct ChatLog {
    fileprivate var sessions = [ChatSession]()
    private var current: Int?
    private(set) var requestIDs = [String?]()

    // Remember a malformed owner for collision checks, never for assigning costs.
    mutating func blockTitle(_ id: String) {
        if let unknown = ChatSession(id: id, owner: nil, cwd: nil, parent: nil, fork: nil) {
            sessions.append(unknown)
        }
        current = nil
    }

    mutating func start(id: String?, owner: String?, cwd: String?, parent: String?, fork: String?) {
        current = nil
        guard let chat = ChatSession(id: id, owner: owner, cwd: cwd, parent: parent, fork: fork) else { return }
        current = sessions.count
        sessions.append(chat)
    }

    mutating func context(_ cwd: String?) {
        guard let current, sessions[current].folder == nil else { return }
        sessions[current].folder = ProjectFolder(cwd, owner: sessions[current].owner)
    }

    mutating func recordRequest() {
        requestIDs.append(current.map { sessions[$0].key })
    }
}

struct ChatCatalog {
    private var sessions = [String: Set<ChatSession>]()
    private var requests = [Event: String]()
    private var conflicts = [Event: Set<String>]()

    private var blocked = Set<String>()

    mutating func include(_ log: ChatLog, allowTitles: Bool) {
        for session in log.sessions {
            sessions[session.key, default: []].insert(session)
            // The scanner intentionally reads just one of several same-named
            // rollouts. We can't verify the owner of a skipped copy.
            if !allowTitles { blocked.insert(session.rawID) }
        }
    }

    mutating func attribute(_ key: Event, to chat: String?) {
        guard let chat else { return }
        if let old = requests[key], old != chat {
            conflicts[key, default: [old]].insert(chat)
        } else {
            requests[key] = chat
        }
    }

    func labels(root: URL) -> [Event: ChatLabel] {
        guard !requests.isEmpty else { return [:] }
        var parents = [String: String](), forks = [String: String]()
        var owners = [String: Set<String>]()
        for (id, copies) in sessions {
            guard let first = copies.first else { continue }
            owners[first.rawID, default: []].insert(first.owner ?? "")
            if let parent = first.parent, sessions[parent] != nil, copies.allSatisfy({ $0.parent == parent }) {
                parents[id] = parent
            }
            if let fork = first.fork, sessions[fork] != nil, copies.allSatisfy({ $0.fork == fork }) {
                forks[id] = fork
            }
        }
        // The optional index has no ownership field. Suppress shared or unscoped IDs.
        let eligible = Set(owners.compactMap { id, scopes in
            scopes.count == 1 && !scopes.contains("") && !blocked.contains(id) ? id : nil
        })
        let names = readTitles(root: root, eligible: eligible)
        let multipleScopes = Set(owners.values.flatMap { $0 }).count > 1
        var labels = [String: ChatLabel]()
        for id in sessions.keys {
            let rootID = ancestor(id, links: parents)
            guard let copies = sessions[rootID], let thread = copies.first else { continue }
            let folders = Set(copies.compactMap(\.folder))
            let hide = thread.owner == nil && multipleScopes
            let folder = folders.count == 1 && !hide ? folders.first : nil
            labels[id] = ChatLabel(id: rootID, projectID: folder?.id ?? "", projectName: folder?.name ?? "No project",
                                   title: names[thread.rawID])
        }
        var result = requests.compactMapValues { labels[$0] }
        // A request replayed in a fork belongs to the original when that copy is present.
        // Unrelated conflicting copies stay in the recorded total without an invented owner.
        for (key, ids) in conflicts {
            let candidates = Set(ids.compactMap { labels[$0] })
            if candidates.count == 1 { continue }
            // A request may have been created after the first fork. Only an
            // ancestor with its own copy of the request can be its origin.
            let originals = Set(ids.map { ancestor($0, links: forks, among: ids) })
            if originals.count == 1, let original = originals.first {
                result[key] = labels[original]
            } else {
                result.removeValue(forKey: key)
            }
        }
        return result
    }

    private func ancestor(_ start: String, links: [String: String], among candidates: Set<String>? = nil) -> String {
        var id = start, result = start, seen = Set<String>()
        while let next = links[id] {
            guard seen.count < 64, seen.insert(id).inserted else { return start }
            id = next
            if candidates?.contains(id) != false { result = id }
        }
        return result
    }
}

// Read only a bounded tail, newest titles first. Re-read independently of the rollout
// cache so a rename or deleted index takes effect even if no usage changed.
private func readTitles(root: URL, eligible: Set<String>) -> [String: String] {
    guard !eligible.isEmpty else { return [:] }
    let file = root.appendingPathComponent("session_index.jsonl")
    let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return [:] }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return [:] }
    let count = Int(min(info.st_size, 16 * 1024 * 1024))
    let offset = info.st_size - off_t(count)
    var bytes = Data(count: count)
    guard bytes.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, count, offset) }) == count else { return [:] }

    struct Row: Decodable { let id, thread_name: String }
    var names = [String: String]()
    let decoder = JSONDecoder()
    var end = bytes.endIndex
    while end > 0 && names.count < eligible.count {
        let previous = bytes[..<end].lastIndex(of: 10)
        if previous == nil && offset != 0 { break } // Partial first row of the tail
        let start = (previous ?? -1) + 1
        let line = bytes[start..<end]
        end = start - 1
        guard !line.isEmpty, line.count <= 32 * 1024,
              let row = try? decoder.decode(Row.self, from: line), eligible.contains(row.id),
              names[row.id] == nil, let title = displayName(row.thread_name) else { continue }
        names[row.id] = title
    }
    return names
}
