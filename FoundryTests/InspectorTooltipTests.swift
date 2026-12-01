import Foundation
import Testing
@testable import Foundry

/// `tooltip` belongs to the whole inspector row rather than to individual control
/// kinds: it is carried on the property definition so every control renders it.
struct InspectorTooltipTests {
    private func definitions(controls: String) throws -> [PartPropertyDefinition] {
        let root = FileManager.default.temporaryDirectory.appending(path: "Tooltip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Resources"), withIntermediateDirectories: true)
        let manifest = """
        {"minimumAPIVersion":1,"id":"uk.co.example.tooltips","title":"Tooltips","version":"1.0.0",
         "description":"Test","group":"Content","inspector":\(controls),"templates":{"html":"part.html"}}
        """
        let template = #"<section class="sample {{ part.class }}" {{ part.attributes }}>x</section>"#
        try manifest.write(to: root.appending(path: "manifest.json"), atomically: true, encoding: .utf8)
        try template.write(to: root.appending(path: "Resources/part.html"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }
        return PartPackageAdapter.definition(from: try PartPackageLoader.load(from: root)).properties
    }

    @Test
    func everyValueControlCarriesItsTooltip() throws {
        let properties = try definitions(controls: """
        [{"type":"text","id":"title","label":"Title","tooltip":"Shown above the copy","defaults":{"xs":"Hi"}},
         {"type":"select","id":"mode","label":"Mode","tooltip":"How it lays out","defaults":{"xs":"a"},"options":[{"value":"a","title":"A"}]},
         {"type":"toggle","id":"flag","label":"Flag","tooltip":"Turns it on","defaults":{"xs":false}},
         {"type":"number","id":"count","label":"Count","defaults":{"xs":1}}]
        """)
        func tooltip(_ id: String) -> String? {
            properties.first { $0.key.rawValue == id }?.tooltip
        }
        #expect(tooltip("title") == "Shown above the copy")
        #expect(tooltip("mode") == "How it lays out")
        #expect(tooltip("flag") == "Turns it on")
        #expect(tooltip("count") == nil)
    }

    @Test
    func presentationOnlyRowsDoNotAdvertiseATooltip() throws {
        let properties = try definitions(controls: """
        [{"type":"divider"},{"type":"spacer"},{"type":"note","title":"Note","body":"Text"}]
        """)
        #expect(!properties.isEmpty)
        #expect(properties.allSatisfy { $0.tooltip == nil })
    }
}
