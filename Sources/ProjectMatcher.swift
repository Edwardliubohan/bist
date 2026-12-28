import Foundation
import os

enum ProjectMatcher {
    private struct Index {
        let projects: [ProjectDescriptor]
        var names = [(id: UUID, phrases: [String])]()
        var owners = [String: Set<UUID>]()

        init(_ projects: [ProjectDescriptor]) {
            self.projects = projects
            for project in projects {
                names.append((project.id, ([project.name] + project.aliases).map(normalized).filter { $0 != " " }))
                for example in project.examples.prefix(60) {
                    for token in tokens(normalized(example)) { owners[token, default: []].insert(project.id) }
                }
            }
        }
    }

    private static let cache = OSAllocatedUnfairLock<Index?>(initialState: nil)

    static func match(_ item: FilingItem, parentProjectID: UUID? = nil, projects: [ProjectDescriptor]) -> FilingResult? {
        func result(_ id: UUID, _ confidence: Double, _ reason: String) -> FilingResult {
            FilingResult(itemID: item.id, projectID: id, confidence: confidence, reason: reason)
        }
        if let parentProjectID { return result(parentProjectID, 1, "Same project as parent") }
        if let directory = item.directory {
            let hits = folderMatches(directory, projects)
            if !hits.isEmpty { return hits.count == 1 ? result(hits.first!, 1, "Its folder belongs here") : nil }
        }
        let index = cache.withLock { cached -> Index in
            if let cached, cached.projects == projects { return cached }
            let next = Index(projects)
            cached = next
            return next
        }
        let text = normalized(item.title + "\n" + item.detail)
        let named = index.names.filter { $0.phrases.contains(where: text.contains) }
        if !named.isEmpty { return named.count == 1 ? result(named[0].id, 0.98, "The title mentions it") : nil }

        let words = tokens(text)
        guard !words.isEmpty else { return nil }
        var scores = [UUID: Double]()
        for word in words {
            guard let ids = index.owners[word] else { continue }
            for id in ids { scores[id, default: 0] += 1 / Double(ids.count * ids.count) }
        }
        let ranked = scores.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= 1,
              best.value - (ranked.dropFirst().first?.value ?? 0) >= 0.9 else { return nil }
        return result(best.key, 0.8, "Like others you filed here")
    }

    private static func folderMatches(_ directory: String, _ projects: [ProjectDescriptor]) -> Set<UUID> {
        let path = directory.split(separator: "/")
        guard !path.contains("..") else { return [] }
        var repo: Substring?
        if let index = path.firstIndex(of: ".t3"), index + 3 < path.count, path[index + 1] == "worktrees" {
            repo = path[index + 2]
        }
        var longest = 0
        var hits = Set<UUID>()
        for project in projects {
            for folder in project.folders where folder.hasPrefix("/") {
                let parts = folder.split(separator: "/")
                guard !parts.isEmpty else { continue }
                let length = directory.hasPrefix("/") && path.starts(with: parts) ? parts.count + 1 : (parts.last == repo ? 1 : 0)
                guard length > 0, length >= longest else { continue }
                if length > longest { hits.removeAll(); longest = length }
                hits.insert(project.id)
            }
        }
        return hits
    }

    private static let locale = Locale(identifier: "en_US_POSIX")
    static func normalized(_ value: String) -> String {
        var output = " "
        for scalar in value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale).unicodeScalars {
            if scalar.properties.isIdeographic {
                if output.last != " " { output.append(" ") }
                output.unicodeScalars.append(scalar)
                output.append(" ")
            } else if CharacterSet.alphanumerics.contains(scalar) {
                output.unicodeScalars.append(scalar)
            } else if output.last != " " { output.append(" ") }
        }
        if output.last != " " { output.append(" ") }
        return output
    }

    static func contains(_ normalizedText: String, _ phrase: String) -> Bool {
        let needle = normalized(phrase)
        return needle != " " && normalizedText.contains(needle)
    }

    private static let common: Set<String> = ["about", "after", "before", "build", "change", "check", "clean", "complete", "create", "draft", "email", "finalize", "finish", "follow", "meeting", "notes", "please", "prepare", "project", "reply", "review", "schedule", "start", "tasks", "today", "tomorrow", "update", "write"]
    private static func tokens(_ normalizedText: String) -> Set<String> {
        Set(normalizedText.split(separator: " ").compactMap { word in
            guard word.count >= 5, word.contains(where: \.isLetter), !common.contains(String(word)) else { return nil }
            if ["subletter", "subletters", "subletting", "sublets"].contains(word) { return "sublet" }
            return String(word)
        })
    }
}
