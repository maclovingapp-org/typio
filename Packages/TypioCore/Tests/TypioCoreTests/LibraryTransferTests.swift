import Foundation
import Testing
@testable import TypioCore

@Suite("Import and export")
struct LibraryTransferTests {
    let work = PortableLibrary.Group(id: UUID(), name: "Work", sortOrder: 0)

    let library: PortableLibrary

    init() {
        library = PortableLibrary(groups: [work], snippets: [
            // Dates round-trip to the millisecond, which is all the export keeps.
            .init(id: UUID(), name: "Work Email", shortcut: "/email", content: "hello@example.com", groupID: work.id,
                  createdAt: Date(timeIntervalSince1970: 1_690_000_000.125), updatedAt: Date(timeIntervalSince1970: 1_690_000_001)),
            .init(id: UUID(), name: "Greeting", shortcut: "/hi", content: "Hi {{cursor}},\n\nThanks 🎉 — ありがとう", notes: "Friendly",
                  trigger: "space", isEnabled: false, isFavorite: true,
                  createdAt: Date(timeIntervalSince1970: 1_700_000_000.25), updatedAt: Date(timeIntervalSince1970: 1_700_000_500.5)),
        ])
    }

    @Test func roundTripsEverything() throws {
        let data = try TypioExportFormat.write(library)
        #expect(try LibraryImport.read(data) == library)
    }

    @Test func writesAVersionedReadableEnvelope() throws {
        let data = try TypioExportFormat.write(library, exportedAt: Date(timeIntervalSince1970: 0))
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"format\" : \"app.typio.export\""))
        #expect(json.contains("\"version\" : 1"))
        #expect(json.contains("\"exportedAt\" : \"1970-01-01T00:00:00.000Z\""))
        #expect(TypioExportFormat.canRead(data))
    }

    @Test func rejectsFilesFromTheFuture() {
        let future = Data(#"{"format":"app.typio.export","version":99,"groups":[],"snippets":[]}"#.utf8)
        #expect(throws: LibraryImportError.newerVersion(99)) { try LibraryImport.read(future) }
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: LibraryImportError.unrecognizedFormat) { try LibraryImport.read(Data("[1,2,3]".utf8)) }
        #expect(throws: LibraryImportError.unrecognizedFormat) { try LibraryImport.read(Data("not json".utf8)) }
    }

    @Test func reportsDamagedFiles() {
        let damaged = Data(#"{"format":"app.typio.export","version":1,"snippets":"oops"}"#.utf8)
        #expect(throws: LibraryImportError.damaged) { try LibraryImport.read(damaged) }
    }

    @Test func ignoresFieldsAddedByLaterMinorVersions() throws {
        var object = try JSONSerialization.jsonObject(with: try TypioExportFormat.write(library)) as! [String: Any]
        object["somethingNew"] = ["future": true]
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(try LibraryImport.read(data).snippets.count == 2)
    }
}
