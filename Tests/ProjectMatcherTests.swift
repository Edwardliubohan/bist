import Foundation

@main
struct ProjectMatcherTests {
    static func main() {
        let work = ProjectDescriptor(id: UUID(), name: "Ratchet", aliases: ["AI", "Maître", "研究计划"], folders: ["/src/ratchet"], examples: ["review contract"])
        let life = ProjectDescriptor(id: UUID(), name: "Life", aliases: ["new home"], folders: ["/src"], examples: ["sublet the condo", "review contract"])
        func match(_ title: String, _ directory: String? = nil, _ parent: UUID? = nil) -> UUID? {
            ProjectMatcher.match(FilingItem(id: "1", title: title, directory: directory), parentProjectID: parent, projects: [life, work])?.projectID
        }
        precondition(match("finalize Ratchet") == work.id)
        precondition(match("email") == nil && match("AI!") == work.id)
        precondition(match("MAITRE") == work.id && match("更新研究计划书") == work.id)
        precondition(match("find subletter") == life.id && match("new-home") == life.id)
        precondition(match("review contract") == nil && match("life AI") == nil)
        precondition(match("Life", "/src/ratchet/ui") == work.id)
        precondition(match("", "/src/ratchety") == life.id)
        precondition(match("", "/src/ratchet", life.id) == life.id)
        precondition(match("", "/src2") == nil)
        precondition(match("Life", "/Users/test/.t3/worktrees/ratchet/thread") == work.id)
        precondition(match("", "/Users/test/.t3/worktrees/ratchety/thread") == nil)
        precondition(match("", "/src/ratchet/../../outside") == nil)
        let other = ProjectDescriptor(id: UUID(), name: "Other", examples: ["sublet"])
        precondition(ProjectMatcher.match(FilingItem(id: "2", title: "sublet"), projects: [other])?.projectID == other.id)
        precondition(ProjectMatcher.match(FilingItem(id: "2", title: "sublet"), projects: [other, life]) == nil)
        let start = Date()
        for _ in 0..<5000 { precondition(match("find subletter") == life.id) }
        print("5000 matches in \(Date().timeIntervalSince(start))s")
    }
}
