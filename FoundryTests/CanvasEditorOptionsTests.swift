import Foundation
import Testing
@testable import Foundry

struct CanvasEditorOptionsTests {
    private func scratchDefaults() throws -> (UserDefaults, String) {
        let suiteName = "CanvasEditorOptionsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (defaults, suiteName)
    }

    @Test
    func everyOptionIsEnabledWithoutStoredValues() throws {
        let (defaults, suiteName) = try scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(CanvasEditorOptions.restored(from: defaults) == CanvasEditorOptions())
    }

    @Test
    func storedOptionsSurviveARestart() throws {
        let (defaults, suiteName) = try scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var options = CanvasEditorOptions()
        options.showsTitles = false
        options.showsOutlines = false
        options.persist(to: defaults)

        #expect(CanvasEditorOptions.restored(from: defaults) == options)
        #expect(!CanvasEditorOptions.restored(from: defaults).showsTitles)
        #expect(!CanvasEditorOptions.restored(from: defaults).showsOutlines)
        #expect(CanvasEditorOptions.restored(from: defaults).showsSelection)
        #expect(CanvasEditorOptions.restored(from: defaults).scrollsToSelection)
    }

    @Test
    func nonBooleanStoredValueFallsBackToTheDefault() throws {
        let (defaults, suiteName) = try scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("no", forKey: AppPreferenceKey.showsCanvasPartLabels)

        #expect(CanvasEditorOptions.restored(from: defaults).showsTitles)
    }
}
