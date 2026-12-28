import Foundation

/// How long a task probably takes. Guessed until you say otherwise.
struct TaskEstimate: Codable, Equatable {
    var minutes: Int
    /// The title the guess was made for. A renamed task is worth another look.
    var title = ""
    var manual = false

    static let choices = [15, 30, 60, 120, 240]
    static func text(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = (Double(minutes) / 60 * 2).rounded() / 2
        let number = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        return number == "1" ? "1 hour" : "\(number) hours"
    }

    /// A rough local guess, so there is a biggest thing before any engine answers.
    static func guess(_ task: TaskItem, openSubtasks: Int) -> Int {
        let words = Set(task.title.lowercased().split { !$0.isLetter }.map(String.init))
        let small: Set<String> = ["email", "reply", "call", "text", "message", "send", "buy", "book", "pay", "rsvp", "schedule", "remind", "ask", "check"]
        let large: Set<String> = ["paper", "essay", "app", "application", "build", "design", "layout", "learn", "learning", "write", "research",
                                  "project", "deck", "presentation", "study", "exam", "finish", "report", "page", "redesign", "thesis"]
        let base = !words.isDisjoint(with: large) ? 120 : !words.isDisjoint(with: small) ? 15 : 45
        return min(480, base + openSubtasks * 30)
    }
}

/// Due dates, estimates and today's one big thing. It lives beside the project
/// details on this Mac, because the synced task record has no room for it.
struct DayPlan: Codable, Equatable {
    struct Pick: Codable, Equatable {
        var day: String
        var taskID: UUID
        /// You chose it. Otherwise it is the longest task on the list.
        var chosen = false
        /// Made with every estimate in hand, so it stays put for the day.
        var settled = false
    }
    /// Calendar days, so a due date never shifts with the time zone.
    var due: [String: String] = [:]
    var estimates: [String: TaskEstimate] = [:]
    var big: Pick? = nil

    init() {}
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        due = try v.decodeIfPresent([String: String].self, forKey: .due) ?? [:]
        estimates = try v.decodeIfPresent([String: TaskEstimate].self, forKey: .estimates) ?? [:]
        big = try v.decodeIfPresent(Pick.self, forKey: .big)
    }

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    /// Overdue, Today, Tomorrow, a weekday this week, then a date.
    static func dueText(_ day: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = date(day, calendar: calendar) else { return day }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ..<0: return days == -1 ? "1 day late" : "\(-days) days late"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    func minutes(_ task: TaskItem, in tasks: [TaskItem]) -> Int {
        if let known = estimate(task) { return known.minutes }
        return TaskEstimate.guess(task, openSubtasks: tasks.filter { $0.parentID == task.id && !$0.completed }.count)
    }
    /// Your own number always stands. A guess only counts for the title it was made for.
    func estimate(_ task: TaskItem) -> TaskEstimate? {
        estimates[task.id.uuidString].flatMap { $0.manual || $0.title == task.title ? $0 : nil }
    }
}

/// What the home page shows, worked out from the tasks and the plan.
struct DayView: Equatable {
    var big: TaskItem? = nil
    var due: [TaskItem] = []
    var next: [TaskItem] = []

    /// `tasks` holds only what may appear, so archived projects are already gone.
    static func make(_ tasks: [TaskItem], plan: DayPlan, today: String) -> DayView {
        let pick = plan.big.flatMap { $0.day == today ? $0.taskID : nil }
        var view = DayView()
        view.big = tasks.first { $0.id == pick }
        let open = tasks.filter { !$0.completed && $0.id != pick }
        view.due = open.filter { task in plan.due[task.id.uuidString].map { $0 <= today } ?? false }
            .enumerated().sorted {
                let first = plan.due[$0.element.id.uuidString]!, second = plan.due[$1.element.id.uuidString]!
                return first == second ? $0.offset < $1.offset : first < second
            }.map(\.element)
        let due = Set(view.due.map(\.id))
        view.next = roots(open + tasks.filter { $0.id == pick && !$0.completed })
            .filter { $0.horizon == .shortTerm && $0.id != pick && !due.contains($0.id) }
        return view
    }

    private static func roots(_ open: [TaskItem]) -> [TaskItem] {
        let ids = Set(open.map(\.id))
        return open.filter { !($0.parentID.map(ids.contains) ?? false) }
    }
    /// What the big thing can be. Later work only steps in when nothing is on for now.
    static func candidates(_ tasks: [TaskItem], plan: DayPlan, today: String) -> [TaskItem] {
        let roots = roots(tasks.filter { !$0.completed })
        let near = roots.filter { task in task.horizon == .shortTerm || (plan.due[task.id.uuidString].map { $0 <= today } ?? false) }
        return near.isEmpty ? roots : near
    }
    /// The longest one. Between equals the first on your list wins.
    static func biggest(_ tasks: [TaskItem], plan: DayPlan, today: String) -> TaskItem? {
        candidates(tasks, plan: plan, today: today).reduce(nil as TaskItem?) { best, task in
            guard let best else { return task }
            return plan.minutes(task, in: tasks) > plan.minutes(best, in: tasks) ? task : best
        }
    }
}
