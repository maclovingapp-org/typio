import SwiftData
@testable import Typio

/// In-memory containers for tests.
///
/// Autosave is off so no timer fires after a test ends, and containers are
/// retained for the life of the test process: SwiftData traps if a context
/// outlives the container it came from.
@MainActor
enum TestContainers {
    private static var retained: [ModelContainer] = []

    static func make() -> ModelContainer {
        let container = TypioModelContainer.makeInMemory()
        container.mainContext.autosaveEnabled = false
        retained.append(container)
        return container
    }
}
