/// Produces the one-line content preview shown in lists and search results.
public enum SnippetPreview {
    /// Collapses runs of whitespace and line breaks to single spaces and caps the length.
    ///
    /// Lists truncate visually as well; the cap keeps very long snippets cheap to lay out.
    public static func make(from content: String, maxLength: Int = 160) -> String {
        var result = ""
        result.reserveCapacity(min(content.count, maxLength))
        var pendingSpace = false
        for character in content {
            if character.isWhitespace {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.append(character)
            if result.count >= maxLength {
                result.append("…")
                break
            }
        }
        return result
    }
}
