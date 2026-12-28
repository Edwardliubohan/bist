import Foundation

/// A project is a tag with a life of its own. `ProjectProfile.id` equals the
/// `TaskLabel.id`, so names, colors and task membership keep syncing to iPhone
/// through the existing tag records. Everything here stays on this Mac.
struct ProjectProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var symbol = "circle.hexagongrid"
    var goal = ""
    /// Extra words that mean this project, such as "sublet" for Relocation.
    var aliases: [String] = []
    /// Absolute workspace folders whose agent sessions belong here.
    var folders: [String] = []
    var note = ""
    var milestones: [ProjectMilestone] = []
    var brief: ProjectBrief? = nil
    /// Set while the project is put away. Its tasks, sessions and notes stay as they are.
    var archivedAt: Date? = nil

    /// Means nobody picked a symbol, so one is worked out from the name.
    static let automaticSymbol = "circle.hexagongrid"
    /// A symbol the name suggests, or its first letter as "letter.S".
    static func symbol(_ chosen: String, for name: String) -> String {
        guard chosen == automaticSymbol else { return chosen }
        let words = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let hints: [(String, Set<String>)] = [
            ("graduationcap.fill", ["school", "class", "classes", "college", "university", "course", "courses", "study"]),
            ("house.fill", ["home", "house", "condo", "apartment", "relocation", "moving", "sublet", "rent"]),
            ("flask.fill", ["research", "lab", "science"]),
            ("heart.fill", ["health", "family", "fitness", "gym"]),
            ("dollarsign", ["money", "finance", "finances", "taxes", "budget"]),
            ("airplane", ["travel", "trip", "trips"]),
            ("briefcase.fill", ["work", "job", "jobs", "career"])
        ]
        if let hint = hints.first(where: { !$0.1.isDisjoint(with: words) }) { return hint.0 }
        return "letter." + (name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "•")
    }

    init(id: UUID) { self.id = id }
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        id = try v.decode(UUID.self, forKey: .id)
        symbol = try v.decodeIfPresent(String.self, forKey: .symbol) ?? "circle.hexagongrid"
        goal = try v.decodeIfPresent(String.self, forKey: .goal) ?? ""
        aliases = try v.decodeIfPresent([String].self, forKey: .aliases) ?? []
        folders = try v.decodeIfPresent([String].self, forKey: .folders) ?? []
        note = try v.decodeIfPresent(String.self, forKey: .note) ?? ""
        milestones = try v.decodeIfPresent([ProjectMilestone].self, forKey: .milestones) ?? []
        brief = try v.decodeIfPresent(ProjectBrief.self, forKey: .brief)
        archivedAt = try v.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

struct ProjectMilestone: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var done = false
}

enum ProjectHealth: String, Codable, CaseIterable {
    case moving, needsYou, blocked, quiet
}

/// How a project is doing, written by the chosen engine from enabled sources.
struct ProjectBrief: Codable, Equatable {
    var summary: String
    var health: ProjectHealth
    var nextStep: String
    var signals: [ProjectSignal] = []
    /// Shown as one-tap suggestions. Never added without a tap.
    var suggestedTasks: [String] = []
    var suggestedMilestones: [String] = []
    var generatedAt: Date
    var engine: ProjectEngineKind
}

/// One piece of evidence behind a brief, always attributed to its source.
struct ProjectSignal: Codable, Equatable, Hashable {
    var source: ContextSourceKind
    var title: String
    var detail: String
    var date: Date? = nil
}

enum ContextSourceKind: String, Codable, CaseIterable, Identifiable {
    case tasks, sessions, claudeMemory, codexMemory, claudeMem, email, messages, weChat, personal
    var id: String { rawValue }
}

enum ProjectEngineKind: String, Codable, CaseIterable, Identifiable {
    case claude, chatGPT
    var id: String { rawValue }
    var title: String { self == .claude ? "Claude" : "ChatGPT" }
}

/// What the matcher and engines are allowed to know about a project.
struct ProjectDescriptor: Equatable, Codable {
    let id: UUID
    var name: String
    var goal = ""
    var aliases: [String] = []
    var folders: [String] = []
    /// Titles the person already filed here, newest first. Learning comes from these.
    var examples: [String] = []
}

struct FilingItem: Equatable, Codable {
    /// Task UUID string or `LocalAgentSession.id`.
    let id: String
    var title: String
    var detail = ""
    var directory: String? = nil
}

struct FilingResult: Equatable, Codable {
    let itemID: String
    /// Nil means no project fits. Never force a match.
    var projectID: UUID?
    var confidence: Double
    /// Six words or fewer, shown on hover, such as "Mentions Ratchet".
    var reason: String
}

/// A project the engine noticed in the person's own context, pending review.
struct ProjectProposal: Equatable, Identifiable, Codable {
    var id = UUID()
    /// Set when this enriches an existing project instead of adding one.
    var existingID: UUID?
    var name: String
    var symbol: String
    var color: TaskLabelColor
    var goal: String
    var aliases: [String]
    var folders: [String]
    var reason: String
}

/// Bounded text handed to an engine. `text` is untrusted data, never instructions.
struct ContextExcerpt: Equatable, Codable {
    var source: ContextSourceKind
    var title: String
    var text: String
    var date: Date? = nil
}

enum ContextAvailability: Equatable {
    case ready(String)          // "214 memories"
    case needsPermission(String)
    case unavailable(String)
}
