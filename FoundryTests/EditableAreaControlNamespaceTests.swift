import Foundation
import Testing
@testable import Foundry

/// Editable areas are stored as implicit properties on the part definition, keyed
/// by their permanent name (`PartPackageAdapter.definition(from:)`). A template can
/// therefore read its own content back through the control namespace:
/// `{{ html("value") }}` declares the area, `{{ control.value }}` reads it.
///
/// The validator built its readable-property set from declared Inspector controls
/// only, so that read was reported as "Unknown property 'value'. Declare it in
/// manifest.json controls." even though it resolves when the part renders. The
/// check runs per declared template file, so instance CSS and editor CSS are
/// covered exactly like the primary HTML template.
struct EditableAreaControlNamespaceTests {
    private func makePackage(
        controls: String = "",
        filesJSON: String = "",
        resources: [String: String] = [:]
    ) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "EditableArea-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Resources"), withIntermediateDirectories: true)
        let manifest = """
        {"minimumAPIVersion":1,"id":"uk.co.example.editablearea","title":"Editable","version":"1.0.0",
         "description":"Test","group":"Content","inspector":[\(controls)],"templates":{"html":"part.html"\(filesJSON)}}
        """
        try manifest.write(to: root.appending(path: "manifest.json"), atomically: true, encoding: .utf8)
        for (name, contents) in resources {
            try contents.write(to: root.appending(path: "Resources/\(name)"), atomically: true, encoding: .utf8)
        }
        return root
    }

    /// Diagnostics whether the loader reports them or rejects the package outright.
    private func messages(for url: URL) -> [String] {
        do {
            return try PartPackageLoader.loadWithDiagnostics(from: url).diagnostics.map(\.message)
        } catch PartPackageLoadingError.invalid(let diagnostics) {
            return diagnostics.map(\.message)
        } catch {
            return ["\(error)"]
        }
    }

    private static let htmlTemplate = #"<section class="sample {{ part.class }}" {{ part.attributes }}>{{ html("value") }}</section>"#

    @Test
    func editableAreaIsReadableThroughTheControlNamespace() throws {
        let url = try makePackage(
            resources: [
                "part.html": #"<section class="sample {{ part.class }}" {{ part.attributes }}>{{ html("value") }}{{ if control.value }}<p>{{ control.value }}</p>{{ endif }}</section>"#
            ]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let messages = self.messages(for: url)
        #expect(!messages.contains { $0.contains("Unknown property") }, "\(messages)")

        // The area is what makes `control.value` resolvable: it is materialised as a
        // property keyed by its permanent name.
        let definition = PartPackageAdapter.definition(from: try PartPackageLoader.load(from: url))
        #expect(definition.properties.contains { $0.key.rawValue == "value" })
    }

    @Test
    func editableAreaIsReadableFromInstanceCSS() throws {
        let url = try makePackage(
            filesJSON: #","files":[{"path":"part.css","scope":"instance"}]"#,
            resources: [
                "part.html": Self.htmlTemplate,
                "part.css": ":instance { --sample: {{ control.value }}; }"
            ]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let messages = self.messages(for: url)
        #expect(!messages.contains { $0.contains("Unknown property") }, "\(messages)")
    }

    @Test
    func editableAreaIsReadableFromEditorCSS() throws {
        let url = try makePackage(
            filesJSON: #","editorCSS":"editor.css""#,
            resources: [
                "part.html": Self.htmlTemplate,
                "editor.css": ":instance { outline: 1px solid {{ control.value }}; }"
            ]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let messages = self.messages(for: url)
        #expect(!messages.contains { $0.contains("Unknown property") }, "\(messages)")
    }

    @Test
    func pageScopedCSSStillCannotUseControlMacros() throws {
        let url = try makePackage(
            filesJSON: #","files":[{"path":"page.css","scope":"page"}]"#,
            resources: [
                "part.html": Self.htmlTemplate,
                "page.css": "{{ control.value }}"
            ]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(self.messages(for: url).contains { $0.contains("Page- and site-scoped templates cannot use instance") })
    }

    @Test
    func unknownPropertyIsStillRejected() throws {
        let url = try makePackage(
            resources: [
                "part.html": #"<section class="sample {{ part.class }}" {{ part.attributes }}>{{ html("value") }}<p>{{ control.missing }}</p></section>"#
            ]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(self.messages(for: url).contains { $0.contains("Unknown property 'missing'") })
    }

    @Test
    func editableAreaStillCannotShadowAControlID() throws {
        let url = try makePackage(
            controls: #"{"type":"text","id":"value","defaults":{"xs":"A"}}"#,
            resources: ["part.html": Self.htmlTemplate]
        )
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(self.messages(for: url).contains { $0.contains("conflicts with a custom control id") })
    }
}
