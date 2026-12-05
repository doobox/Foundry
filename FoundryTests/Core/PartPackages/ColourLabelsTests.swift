import Foundation
import Testing
@testable import Foundry

/// `label` on a `colourControls` group names the pickers it includes.
///
/// The pickers carry their own names from the control group's definition — Theme, Foreground, Background,
/// Border, Link — which is right for a group called "Colours" and wrong for a part that uses one picker to mean
/// something more specific: a gauge's value and its scale, a badge's ink. `label` is one entry per included
/// picker, in `include`'s order.
@MainActor
struct ColourLabelsTests {
    private func compile(_ controls: String) async throws -> PartDefinition {
        await PartPackageCatalog.shared.waitUntilLoaded()
        let compiled = HTMLPartPrototype.compile(
            html: #"<div class="{{ part.class }}" {{ part.attributes }}>Colour</div>"#, css: "", javaScript: "", controls: controls)
        return try #require(compiled.definition, "\(compiled.diagnostics)")
    }

    private func labels(_ definition: PartDefinition) -> [String: String] {
        Dictionary(uniqueKeysWithValues: definition.properties.map { ($0.key.rawValue, $0.label) })
    }

    @Test(.timeLimit(.minutes(1)))
    func labelsNameTheIncludedPickersAndNothingElse() async throws {
        let controls = #"""
        [{"type":"colourControls","id":"paint","include":["foregroundColor","backgroundColor"],"label":["Value","Scale"]}]
        """#
        let byKey = labels(try await compile(controls))

        #expect(byKey["paint.foreground"] == "Value")
        #expect(byKey["paint.background"] == "Scale")

        // a label names a picker, not the rows that configure it
        #expect(byKey["paint.foreground_variant"] == "Variant")
        #expect(byKey["paint.foreground_opacity"] == "Opacity")
    }

    @Test(.timeLimit(.minutes(1)))
    func anEmptyEntryKeepsTheGroupsOwnName() async throws {
        let controls = #"""
        [{"type":"colourControls","id":"paint","include":["foregroundColor","backgroundColor"],"label":["","Scale"]}]
        """#
        let byKey = labels(try await compile(controls))

        #expect(byKey["paint.foreground"] == "Foreground")
        #expect(byKey["paint.background"] == "Scale")
    }

    @Test(.timeLimit(.minutes(1)))
    func aShortArrayLeavesTheRestOfThePickersAlone() async throws {
        let controls = #"""
        [{"type":"colourControls","id":"paint","include":["themeColors","foregroundColor","borderColor"],"label":["Tone"]}]
        """#
        let byKey = labels(try await compile(controls))

        #expect(byKey["paint.theme"] == "Tone")
        #expect(byKey["paint.foreground"] == "Foreground")
        #expect(byKey["paint.border"] == "Border")
    }

    @Test(.timeLimit(.minutes(1)))
    func spacesAreNotALabel() async throws {
        let controls = #"""
        [{"type":"colourControls","id":"paint","include":["foregroundColor"],"label":["   "]}]
        """#
        let byKey = labels(try await compile(controls))

        #expect(byKey["paint.foreground"] == "Foreground")
    }

    @Test(.timeLimit(.minutes(1)))
    func aBareStringIsWarnedAboutAndNamesTheFirstPicker() async throws {
        await PartPackageCatalog.shared.waitUntilLoaded()
        let controls = #"""
        [{"type":"colourControls","id":"paint","include":["foregroundColor","backgroundColor"],"label":"Value"}]
        """#
        let compiled = HTMLPartPrototype.compile(
            html: #"<div class="{{ part.class }}" {{ part.attributes }}>Colour</div>"#, css: "", javaScript: "", controls: controls)
        let definition = try #require(compiled.definition, "\(compiled.diagnostics)")

        #expect(compiled.diagnostics.contains { $0.location.hasSuffix(".label") },
            "a label that names one picker of two has to be pointed out: \(compiled.diagnostics)")
        #expect(labels(definition)["paint.foreground"] == "Value")
        #expect(labels(definition)["paint.background"] == "Background")
    }

    @Test(.timeLimit(.minutes(1)))
    func moreEntriesThanPickersIsAnError() async throws {
        await PartPackageCatalog.shared.waitUntilLoaded()
        let controls = #"""
        [{"type":"colourControls","id":"paint","include":["foregroundColor"],"label":["Value","Scale"]}]
        """#
        let diagnostics = HTMLPartPrototype.compile(
            html: #"<div class="{{ part.class }}" {{ part.attributes }}>Colour</div>"#, css: "", javaScript: "", controls: controls).diagnostics

        #expect(diagnostics.contains { $0.location.hasSuffix(".label") && $0.severity == .error }, "\(diagnostics)")
    }

    @Test(.timeLimit(.minutes(1)))
    func anotherGroupCannotBorrowTheKey() async throws {
        await PartPackageCatalog.shared.waitUntilLoaded()
        let controls = #"""
        [{"type":"background","id":"paint","label":["Value"]}]
        """#
        let diagnostics = HTMLPartPrototype.compile(
            html: #"<div class="{{ part.class }}" {{ part.attributes }}>Colour</div>"#, css: "", javaScript: "", controls: controls).diagnostics

        #expect(diagnostics.contains { $0.location.hasSuffix(".label") }, "\(diagnostics)")
    }
}
