import Foundation

/// One commit as listed by `git log`.
package struct Commit: Identifiable, Sendable {
    package let hash: String
    package let parents: [String]
    package let author: String
    package let date: Date
    package let refs: [String]
    package let subject: String
    package var id: String { hash }
    package var shortHash: String { String(hash.prefix(7)) }

    /// A name the commit carries: a branch, a remote's branch or a tag
    package struct Label: Equatable, Sendable {
        package let name: String
        package let isTag: Bool
        /// The branch that is checked out
        package let isHead: Bool

        package init(name: String, isTag: Bool = false, isHead: Bool = false) {
            self.name = name
            self.isTag = isTag
            self.isHead = isHead
        }
    }

    /// The names in `refs` without what git writes around them ("HEAD -> main", "tag: v1"). HEAD on its own,
    /// a remote's HEAD and the stash are not names of anything.
    package var labels: [Label] {
        refs.compactMap { ref in
            if ref.hasPrefix("HEAD -> ") { return Label(name: String(ref.dropFirst("HEAD -> ".count)), isHead: true) }
            if ref.hasPrefix("tag: ") { return Label(name: String(ref.dropFirst("tag: ".count)), isTag: true) }
            // What else `git log --all` lists is written with its full name: the stash ("refs/stash")
            if ref == "HEAD" || ref.hasSuffix("/HEAD") || ref.hasPrefix("refs/") { return nil }
            return Label(name: ref)
        }
    }

    /// The branches whose history has the commit, read from the commits the graph lists (children before
    /// their parents, as `git log --topo-order` gives them): every commit that descends from it comes before
    /// it in the list, so one pass upwards finds them all. git is not asked.
    package static func branches(containing hash: String, in commits: [Commit]) -> [String] {
        guard let start = commits.firstIndex(where: { $0.hash == hash }) else { return [] }
        var descendants: Set<String> = [hash]
        var names: [String] = []
        for index in stride(from: start, through: 0, by: -1) {
            let commit = commits[index]
            guard commit.hash == hash || commit.parents.contains(where: descendants.contains) else { continue }
            descendants.insert(commit.hash)
            for label in commit.labels where !label.isTag && !names.contains(label.name) { names.append(label.name) }
        }
        return names
    }

    package init(hash: String, parents: [String], author: String, date: Date, refs: [String], subject: String) {
        self.hash = hash
        self.parents = parents
        self.author = author
        self.date = date
        self.refs = refs
        self.subject = subject
    }
}
