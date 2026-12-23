import Foundation

/// The minimal information about a snippet the validator needs.
public struct ShortcutCandidate: Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var shortcut: String
    public var trigger: ExpansionTrigger
    public var isEnabled: Bool

    public init(id: UUID, name: String, shortcut: String, trigger: ExpansionTrigger, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.shortcut = shortcut
        self.trigger = trigger
        self.isEnabled = isEnabled
    }
}

/// A problem with a shortcut. Errors make a shortcut unusable; warnings are advisory.
public enum ShortcutIssue: Hashable, Sendable {
    /// The shortcut is empty, so the snippet can never expand.
    case missing
    /// Shortcuts can't contain spaces, tabs or line breaks, because those end a shortcut.
    case containsWhitespace
    /// Another snippet already uses exactly this shortcut.
    case duplicate(of: ShortcutCandidate)
    /// An immediate shortcut that is a prefix of this one fires first, so this one can never be typed.
    case shadowed(by: ShortcutCandidate)
    /// This immediate shortcut is a prefix of another one and will prevent it from being typed.
    case shadows(ShortcutCandidate)
    /// Very short shortcuts are easy to trigger by accident.
    case tooShort
    /// Shortcuts made only of letters can collide with ordinary words.
    case resemblesWord

    public enum Severity: Sendable, Comparable {
        case warning
        case error
    }

    public var severity: Severity {
        switch self {
        case .missing, .containsWhitespace, .duplicate, .shadowed:
            .error
        case .shadows, .tooShort, .resemblesWord:
            .warning
        }
    }
}

/// Validates shortcuts and detects ambiguity between snippets.
///
/// Typio never allows two enabled snippets to compete for the same keystrokes,
/// so duplicates and unreachable shortcuts are reported as errors. Style issues
/// such as very short shortcuts are warnings: advanced users may want them.
public struct ShortcutValidator: Sendable {
    /// Shortcuts at or below this length trigger a warning.
    public static let shortShortcutLength = 2

    public var isCaseSensitive: Bool

    public init(isCaseSensitive: Bool = true) {
        self.isCaseSensitive = isCaseSensitive
    }

    /// Returns every issue for `candidate` compared with `others`, most severe first.
    ///
    /// `others` may include the candidate itself; it's skipped by id.
    public func issues(for candidate: ShortcutCandidate, among others: [ShortcutCandidate]) -> [ShortcutIssue] {
        let shortcut = candidate.shortcut
        guard !shortcut.isEmpty else { return [.missing] }

        var issues: [ShortcutIssue] = []
        if shortcut.contains(where: \.isWhitespace) {
            issues.append(.containsWhitespace)
        }

        let key = normalized(shortcut)
        for other in others where other.id != candidate.id && !other.shortcut.isEmpty {
            let otherKey = normalized(other.shortcut)
            if otherKey == key {
                issues.append(.duplicate(of: other))
            } else if other.trigger == .immediate, key.hasPrefix(otherKey) {
                issues.append(.shadowed(by: other))
            } else if candidate.trigger == .immediate, otherKey.hasPrefix(key) {
                issues.append(.shadows(other))
            }
        }

        if shortcut.count <= Self.shortShortcutLength {
            issues.append(.tooShort)
        } else if shortcut.allSatisfy(\.isLetter) {
            issues.append(.resemblesWord)
        }

        return issues.sorted { $0.severity > $1.severity }
    }

    /// Ids of snippets whose shortcut has at least one error-level issue.
    ///
    /// Runs in roughly linear time for typical libraries so it can back list badges.
    public func conflictingIDs(in candidates: [ShortcutCandidate]) -> Set<UUID> {
        var result = Set<UUID>()
        var byKey: [String: [ShortcutCandidate]] = [:]
        for candidate in candidates where !candidate.shortcut.isEmpty {
            byKey[normalized(candidate.shortcut), default: []].append(candidate)
        }

        for (key, group) in byKey {
            if group.count > 1 {
                result.formUnion(group.map(\.id))
            }
            // An immediate shortcut makes every longer shortcut starting with it unreachable.
            // Checking each proper prefix keeps this proportional to shortcut length.
            var prefix = key
            prefix.removeLast()
            while !prefix.isEmpty {
                if let blockers = byKey[prefix], blockers.contains(where: { $0.trigger == .immediate }) {
                    result.formUnion(group.map(\.id))
                    break
                }
                prefix.removeLast()
            }
        }
        return result
    }

    private func normalized(_ shortcut: String) -> String {
        isCaseSensitive ? shortcut : shortcut.lowercased()
    }
}
