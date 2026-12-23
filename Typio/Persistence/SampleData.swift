#if DEBUG
import Foundation
import SwiftData
import TypioCore

/// Realistic development data, compiled into Debug builds only.
///
/// It is only ever written to an in-memory store, so it can't leak into a
/// user's library. Launch with `-TypioUseSampleData YES` to use it, and add
/// `-TypioStressSnippetCount 5000` to generate extra snippets for performance work.
enum SampleData {
    static var requestedSnippetCount: Int? {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "TypioUseSampleData") else { return nil }
        return max(0, defaults.integer(forKey: "TypioStressSnippetCount"))
    }

    static func populate(_ context: ModelContext, snippetCount extraCount: Int = 0) {
        let groups = ["Personal", "Work", "Email", "Development"].enumerated().map { index, name in
            SnippetGroup(name: name, sortOrder: index)
        }
        groups.forEach(context.insert)
        let personal = groups[0], work = groups[1], email = groups[2], development = groups[3]

        let samples: [(String, String, String, SnippetGroup?)] = [
            ("Work Email", ";email", "hello@example.com", work),
            ("Meeting", ";meet", "Here's the meeting link: https://meet.example.com", work),
            ("Thank You", ";thanks", "Thanks for reaching out. I appreciate it!", email),
            ("Today", ";today", "{{date}}", nil),
            ("Greeting", ";hi", "Hi {{cursor}},", email),
            ("Home Address", ";addr", "1 Infinite Loop\nCupertino, CA 95014\nUnited States", personal),
            ("Email Signature", ";sig", "Best regards,\n\nAlex Morgan\nProduct Designer · Example Co.\n+1 (555) 010-2030", email),
            ("Follow Up", ";fu", "Just following up on my note from last week — happy to find a time that works for you. {{cursor}}", email),
            ("Swift Guard", ";guard", "guard let value else {\n    return\n}", development),
            ("Regarding", ";re", "Regarding \"{{clipboard}}\", ", email),
            ("Merci", ";merci", "Merci beaucoup pour votre aide ! 🙏", personal),
            ("Arigatou", ";arigato", "ありがとうございます。よろしくお願いいたします。", personal),
            ("Standup Notes", ";standup", "Yesterday:\n- \n\nToday:\n- \n\nBlockers:\n- None", work),
            ("Timestamp", ";now", "{{date}} at {{time}}", development),
        ]

        var snippets: [Snippet] = []
        for (index, sample) in samples.enumerated() {
            let snippet = Snippet(name: sample.0, shortcut: sample.1, content: sample.2, group: sample.3)
            snippet.createdAt = Date.now.addingTimeInterval(Double(-index) * 86_400)
            snippet.updatedAt = snippet.createdAt
            context.insert(snippet)
            snippets.append(snippet)
        }
        snippets[0].isFavorite = true
        snippets[6].isFavorite = true
        snippets[6].notes = "Used for external email only."
        snippets[9].isEnabled = false

        let trashed = Snippet(name: "Old Office Address", shortcut: ";oldaddr", content: "500 Market Street, San Francisco", group: personal)
        trashed.trashedAt = .now
        context.insert(trashed)

        for index in 0..<extraCount {
            let snippet = Snippet(
                name: "Generated Snippet \(index + 1)",
                shortcut: ";gen\(index + 1)",
                content: "Generated content number \(index + 1). " + String(repeating: "Lorem ipsum dolor sit amet. ", count: index % 12),
                group: groups[index % groups.count]
            )
            context.insert(snippet)
        }

        populateStats(context, snippets: snippets)

        try? context.save()
    }

    /// A believable history for the stats view: two Macs, over a year, with
    /// quiet weekends, a gap, and an estimate of use from before it began.
    private static func populateStats(_ context: ModelContext, snippets: [Snippet]) {
        let calendar = Calendar.current
        let macs = [UUID(), UUID()]
        for offset in 0..<430 where offset % 37 != 20 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: .now) else { continue }
            let day = StatsDay.key(for: date, calendar: calendar)
            let isWeekend = calendar.isDateInWeekend(date)
            for (index, snippet) in snippets.enumerated() where (offset + index * 3) % (isWeekend ? 11 : 3) == 0 {
                let uses = 1 + (offset + index) % 5
                let saved = TypingSavings.charactersSaved(inserted: snippet.content, typed: snippet.shortcut)
                let key = TypingStatKey(device: macs[index % 2], day: day, snippet: snippet.id)
                context.insert(TypingStat(key: key, count: TypingStatCount(characters: uses * saved, expansions: uses), resetAt: nil))
            }
        }
        context.insert(TypingStat(key: .estimate(snippet: snippets[6].id), count: TypingStatCount(characters: 9_400, expansions: 110), resetAt: nil))
    }
}
#endif
