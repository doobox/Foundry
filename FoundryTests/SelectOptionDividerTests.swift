import Foundation
import Testing
@testable import Foundry

/// A select option titled exactly `---` is a menu separator: it keeps a `value` so
/// manifests stay uniform, but it is never selectable, never emitted and never a
/// segment. See `PartPackageAdapter.choices(from:)`.
struct SelectOptionDividerTests {
    private func makePackage(options: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "SelectDivider-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Resources"), withIntermediateDirectories: true)
        let manifest = """
        {"minimumAPIVersion":1,"id":"uk.co.example.selectdivider","title":"Divider","version":"1.0.0",
         "description":"Test","group":"Content","inspector":[
           {"type":"select","id":"mode","label":"Mode","defaults":{"xs":"a"},"options":\(options)}],
         "templates":{"html":"part.html"}}
        """
        let template = #"<section class="sample {{ part.class }}" {{ part.attributes }}>{{ control.mode }}</section>"#
        try manifest.write(to: root.appending(path: "manifest.json"), atomically: true, encoding: .utf8)
        try template.write(to: root.appending(path: "Resources/part.html"), atomically: true, encoding: .utf8)
        return root
    }

    private func choices(options: String) throws -> [PartPropertyChoice] {
        let url = try makePackage(options: options)
        defer { try? FileManager.default.removeItem(at: url) }
        let definition = PartPackageAdapter.definition(from: try PartPackageLoader.load(from: url))
        guard case .choice(let choices)? = definition.properties.first(where: { $0.key.rawValue == "mode" })?.control else {
            Issue.record("expected a select choice control")
            return []
        }
        return choices
    }

    @Test
    func dividerSeparatesTheFollowingChoice() throws {
        let choices = try choices(options: """
        [{"value":"a","title":"A"},{"value":"","title":"---"},{"value":"b","title":"B"}]
        """)
        #expect(choices.map(\.value) == ["a", "b"])
        #expect(choices.map(\.separatorBefore) == [false, true])
    }

    @Test
    func dividerEntriesNeverBecomeChoices() throws {
        let choices = try choices(options: """
        [{"value":"---","title":"---"},{"value":"a","title":"A"},{"value":"","title":"---"},{"value":"","title":"---"},{"value":"b","title":"B"},{"value":"x","title":"---"}]
        """)
        #expect(choices.map(\.value) == ["a", "b"])
        #expect(choices.map(\.separatorBefore) == [false, true])
        #expect(!choices.contains { $0.label == "---" })
    }

    @Test
    func titleIsMatchedAfterTrimming() throws {
        let choices = try choices(options: """
        [{"value":"a","title":"A"},{"value":"","title":" --- "},{"value":"b","title":"B"}]
        """)
        #expect(choices.map(\.separatorBefore) == [false, true])
    }
}
