import Foundation

@main
struct DayPlanTests {
    static func main() throws {
        var checks = 0
        func expect(_ value: Bool, _ message: String) { precondition(value, message); checks += 1 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 23, minute: 30))!
        let today = DayPlan.day(now, calendar: calendar)
        expect(today == "2026-12-27", "The day is the one on your clock, not in UTC")
        expect(DayPlan.date(today, calendar: calendar) == calendar.startOfDay(for: now), "A day reads back as its own start")
        let words = ["2026-12-25", "2026-12-26", "2026-12-27", "2026-12-28"].map { DayPlan.dueText($0, now: now, calendar: calendar) }
        expect(words == ["2 days late", "1 day late", "Today", "Tomorrow"], "Due dates read as plain words")

        let paper = TaskItem(title: "Econ paper"), email = TaskItem(title: "Email Sam")
        var later = TaskItem(title: "Learn to sail"); later.horizon = .longerTerm
        var part = TaskItem(title: "Find sources"); part.parentID = paper.id
        let tasks = [email, paper, part, later]
        var plan = DayPlan()
        expect(DayView.biggest(tasks, plan: plan, today: today)?.id == paper.id, "The longest task on for now is the big thing")
        expect(DayView.candidates([later], plan: plan, today: today).map(\.id) == [later.id], "Later work steps in when nothing is on for now")
        plan.estimates[email.id.uuidString] = TaskEstimate(minutes: 500, title: "Old title")
        expect(DayView.biggest(tasks, plan: plan, today: today)?.id == paper.id, "A guess for an old title does not count")
        plan.estimates[email.id.uuidString] = TaskEstimate(minutes: 500, manual: true)
        expect(DayView.biggest(tasks, plan: plan, today: today)?.id == email.id, "Your own number always does")

        plan.big = .init(day: today, taskID: paper.id)
        plan.due = [part.id.uuidString: "2026-12-27", later.id.uuidString: "2026-12-20", email.id.uuidString: "2026-12-28"]
        let view = DayView.make(tasks, plan: plan, today: today)
        expect(view.big?.id == paper.id, "The pick leads")
        expect(view.due.map(\.id) == [later.id, part.id], "Late work comes first, and subtasks can be due")
        expect(view.next.map(\.id) == [email.id], "What is left for now follows, without subtasks or repeats")
        expect(DayView.make(tasks, plan: plan, today: "2026-12-28").big == nil, "Yesterday’s pick does not carry over")

        expect(try JSONDecoder().decode(DayPlan.self, from: Data("{}".utf8)) == DayPlan(), "An empty plan still opens")
        expect(try JSONDecoder().decode(DayPlan.self, from: JSONEncoder().encode(plan)) == plan, "A plan reads back whole")
        expect([15, 60, 90, 240].map(TaskEstimate.text) == ["15 min", "1 hour", "1.5 hours", "4 hours"], "Estimates read as plain time")
        print("PASS: \(checks) day plan checks")
    }
}
