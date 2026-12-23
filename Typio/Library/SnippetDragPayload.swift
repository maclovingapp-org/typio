import CoreTransferable
import UniformTypeIdentifiers

extension UTType {
    /// Private drag type for moving snippets within Typio. Declared in Info.plist.
    nonisolated static let typioSnippetReference = UTType(exportedAs: "app.typio.snippet-reference")
}

/// What travels when snippets are dragged.
///
/// Inside Typio the ids let the sidebar move snippets between groups. Dropped
/// into another app, the snippet content arrives as plain text.
nonisolated struct SnippetDragPayload: Codable, Sendable, Transferable {
    let snippetIDs: [UUID]
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .typioSnippetReference)
        ProxyRepresentation(exporting: \.text)
    }
}
