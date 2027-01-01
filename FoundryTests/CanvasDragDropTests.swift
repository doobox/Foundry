import Foundation
import Testing
@testable import Foundry

struct CanvasDragDropTests {
    @Test
    func decodesInsertAndMoveMessages() throws {
        let targetID = UUID()
        let sourceID = UUID()
        let insert = CanvasMessage.decode([
            "version": 1,
            "event": "insertPart",
            "partType": "foundry.content.button",
            "placement": ["kind": "inside", "targetID": targetID.uuidString]
        ])
        let move = CanvasMessage.decode([
            "version": 1,
            "event": "movePart",
            "partID": sourceID.uuidString,
            "placement": ["kind": "after", "targetID": targetID.uuidString]
        ])
        let copy = CanvasMessage.decode([
            "version": 1,
            "event": "movePart",
            "partID": sourceID.uuidString,
            "isCopy": true,
            "placement": ["kind": "after", "targetID": targetID.uuidString]
        ])

        #expect(insert?.partType == .button)
        #expect(insert?.placement?.partPlacement == .inside(targetID))
        #expect(move?.partID == sourceID)
        #expect(move?.placement?.partPlacement == .after(targetID))
        #expect(move?.isCopy == nil)
        #expect(copy?.isCopy == true)
    }

    @Test
    func decodesExistingAndFinderImageInsertMessages() {
        let assetID = UUID()
        let existing = CanvasMessage.decode([
            "version": 1,
            "event": "insertImagePart",
            "assetID": assetID.uuidString,
            "placement": ["kind": "end"]
        ])
        let finder = CanvasMessage.decode([
            "version": 1,
            "event": "insertImagePart",
            "assetFilename": "photo.png",
            "assetMediaType": "image/png",
            "assetData": Data([1, 2, 3]).base64EncodedString(),
            "placement": ["kind": "end"]
        ])

        #expect(existing?.assetID == assetID)
        #expect(existing?.event == .insertImagePart)
        #expect(finder?.assetFilename == "photo.png")
        #expect(finder?.event == .insertImagePart)
    }

    @Test
    func rejectsIncompletePlacementMessages() {
        #expect(CanvasMessage.decode([
            "version": 1,
            "event": "insertPart",
            "partType": "text",
            "placement": ["kind": "inside"]
        ]) == nil)
        #expect(CanvasMessage.decode([
            "version": 1,
            "event": "movePart",
            "partID": UUID().uuidString,
            "placement": ["kind": "unknown"]
        ]) == nil)
    }

    @Test
    func structureDragPayloadDistinguishesLibraryPartsFromExistingNodes() {
        let nodeID = UUID()
        let libraryValue = PartDragPayload.library(.grid).stringValue
        let nodeValue = PartDragPayload.node(nodeID).stringValue

        #expect(PartDragPayload(libraryValue) == .library(.grid))
        #expect(PartDragPayload(nodeValue) == .node(nodeID))
        #expect(nodeValue == "foundry-node:\(nodeID.uuidString)")
        #expect(PartDragPayload(nodeID.uuidString) == nil)
        #expect(PartDragPayload("foundry-part-type:") == nil)
        #expect(PartDragPayload("not-a-part") == nil)
    }

    @Test
    func clipboardDragPayloadNamesItsDocumentOnly() {
        let siteID = UUID()
        let value = PartDragPayload.clipboard(siteID).stringValue

        #expect(value == "foundry-clipboard:\(siteID.uuidString)")
        #expect(PartDragPayload(value) == .clipboard(siteID))
        #expect(PartDragPayload("foundry-clipboard:") == nil)
    }

    @Test
    func decodesClipboardPasteWithItsPlacement() {
        let containerID = UUID()
        let siteID = UUID()
        let paste = CanvasMessage.decode([
            "version": 1,
            "event": "pasteParts",
            "clipboardOwner": siteID.uuidString,
            "placement": ["kind": "inside", "targetID": containerID.uuidString, "slotID": "content"]
        ])

        #expect(paste?.clipboardOwner == siteID)
        #expect(paste?.placement?.partPlacement == .insideSlot(containerID, "content"))
    }

    @Test
    func rejectsAClipboardOwnerWithoutAPastePlacement() {
        let siteID = UUID()
        let containerID = UUID()

        #expect(CanvasMessage.decode([
            "version": 1,
            "event": "pasteParts",
            "clipboardOwner": siteID.uuidString
        ]) == nil)
        #expect(CanvasMessage.decode([
            "version": 1,
            "event": "insertPart",
            "partType": "foundry.content.button",
            "clipboardOwner": siteID.uuidString,
            "placement": ["kind": "inside", "targetID": containerID.uuidString]
        ]) == nil)
    }

    @Test @MainActor
    func canvasRendersExplicitDropZonesForEmptyTargets() {
        let emptyPage = Page(title: "Empty", slug: "empty", parts: [])
        let container = PartNode.make(.section)
        // Flex and Grid start with three items; empty them to get drop zones.
        var flex = PartNode.make(.stack)
        flex.children = []
        var grid = PartNode.make(.grid)
        grid.children = []
        let paragraph = PartNode.make(.paragraph)
        let partPage = Page(
            title: "Drop zones",
            slug: "drop-zones",
            parts: [container, flex, grid, paragraph]
        )
        let renderer = HTMLPageRenderer()

        let emptyHTML = renderer.render(page: emptyPage, theme: .standard)
        let partHTML = renderer.render(page: partPage, theme: .standard)

        #expect(emptyHTML.contains("data-foundry-root-drop-zone"))
        #expect(partHTML.contains("data-foundry-empty-parent=\"\(container.id.uuidString)\""))
        #expect(partHTML.contains("data-foundry-empty-parent=\"\(flex.id.uuidString)\""))
        #expect(partHTML.contains("data-foundry-empty-parent=\"\(grid.id.uuidString)\""))
        #expect(partHTML.contains("data-foundry-adjacent-target=\"\(paragraph.id.uuidString)\""))
    }

    @Test @MainActor
    func canvasScriptMapsExplicitZonesToPlacementKinds() {
        let script = WebCanvasView.Coordinator.interactionScript

        #expect(script.contains("data-foundry-empty-parent"))
        #expect(script.contains("kind: 'inside'"))
        #expect(script.contains("data-foundry-root-drop-zone"))
        #expect(script.contains("kind: 'end'"))
        #expect(script.contains("data-foundry-adjacent-target"))
        #expect(script.contains("foundry-image-asset:"))
        #expect(script.contains("insertImagePart"))
        #expect(script.contains("foundry-clipboard:"))
        #expect(script.contains("message.clipboardOwner"))
        #expect(script.contains("const insertionFlow = element =>"))
        #expect(script.contains("style.flexDirection === 'row-reverse'"))
        #expect(script.contains("style.gridTemplateColumns"))
        #expect(script.contains("candidate.axis === 'inline'"))
        #expect(script.contains("dropChrome.style.setProperty('width', '4px'"))
    }
}

@MainActor
struct CanvasInsertionEditingTests {
    @Test
    func insertionParticipatesInUndoAndRedo() throws {
        let document = FoundryDocument()
        let undoManager = UndoManager()
        let editor = ProjectEditor(document: document, undoManager: undoManager)
        let page = try #require(document.site.pages.first)
        let originalCount = page.parts.count

        let insertedID = try #require(
            editor.insertPart(type: .button, on: page.id, placement: .end)
        )
        #expect(document.site.pages[0].parts.node(withID: insertedID) != nil)
        #expect(document.site.pages[0].parts.count == originalCount + 1)

        undoManager.undo()
        #expect(document.site.pages[0].parts.count == originalCount)

        undoManager.redo()
        #expect(document.site.pages[0].parts.node(withID: insertedID) != nil)
    }

    @Test
    func libraryInsertionSupportsInsideAfterAndRootPlacements() async throws {
        // Placement inside a container needs its drop zones, which come from
        // the loaded built-in pack.
        await PartPackageCatalog.shared.waitUntilLoaded()
        let document = TestSiteFixtures.populatedDocument()
        let editor = ProjectEditor(document: document, undoManager: nil)
        let page = try #require(document.site.pages.first)
        let container = try #require(page.parts.first)
        let leaf = try #require(container.children.first)

        let insideID = try #require(editor.insertPart(type: .image, on: page.id, placement: .inside(container.id)))
        let afterID = try #require(editor.insertPart(type: .divider, on: page.id, placement: .after(leaf.id)))
        let rootID = try #require(editor.insertPart(type: .grid, on: page.id, placement: .end))
        let updated = document.site.pages[0]

        #expect(updated.parts[0].children.node(withID: insideID) != nil)
        #expect(updated.parts[0].children.node(withID: afterID) != nil)
        #expect(updated.parts.last?.id == rootID)
    }

    @Test
    func pastingIntoADropZoneSlotKeepsThePartsInThatSlot() throws {
        let manifest = try JSONDecoder().decode(PartPackageManifest.self, from: Data("""
        {"minimumAPIVersion":1,"id":"test.clipboard.\(UUID().uuidString.lowercased())","title":"Clipboard",
         "version":"1.0.0","group":"Layout","description":"Test",
         "inspector":[{"type":"number","id":"width","responsive":true,"defaults":{"xs":100}}],
         "templates":{"html":"part.html"}}
        """.utf8))
        let package = LoadedPartPackage(
            manifest: manifest,
            rootURL: URL(fileURLWithPath: "/tmp/clipboard-fixture"),
            htmlTemplate: "<section {{ part.attributes }}>{{ dropZone(\"content\") }}</section>",
            css: ":instance { width: {{ control.width }}px; }", pageCSS: "", siteCSS: "", placedHTML: [],
            instanceJavaScript: "", pageJavaScript: "", instancePHP: "", pagePHP: "", editorCSS: "",
            updateSourceURL: nil, imageMetadata: [:]
        )
        PartRegistry.register(package)
        defer { PartRegistry.unregisterPackage(identifier: package.manifest.identifier) }
        let container = PartNode.make(PartType(rawValue: package.manifest.identifier))
        let site = Site(name: "Clipboard", pages: [Page(title: "Home", slug: "index", parts: [container])])
        let document = FoundryDocument(site: site)
        let editor = ProjectEditor(document: document, undoManager: nil)
        let slotID = package.dropZoneSlotID(for: "content")

        let pasted = editor.pasteParts(
            [PartNode.make(.paragraph), PartNode.make(.button)],
            on: site.pages[0].id,
            placement: .insideSlot(container.id, slotID)
        )
        let children = try #require(document.site.pages[0].parts.node(withID: container.id)).children

        #expect(pasted.count == 2)
        #expect(children.map(\.id) == pasted)
        #expect(children.map(\.slotID) == [slotID, slotID])
        #expect(editor.pasteParts(
            [PartNode.make(.paragraph)],
            on: site.pages[0].id,
            placement: .insideSlot(container.id, "no-such-slot")
        ).isEmpty)
    }

    @Test
    func adjacentAndInsidePlacementsNormalizeSlotMembership() async {
        await PartPackageCatalog.shared.waitUntilLoaded()
        var target = PartNode.make(.paragraph)
        target.slotID = "secondary"
        var parent = PartNode.make(.section)
        parent.children = [target]
        var moving = PartNode.make(.image)
        moving.slotID = "stale-slot"
        var parts = [moving, parent]

        let inserted = PartNode.make(.button)
        let didInsert = parts.insert(inserted, at: .before(target.id))
        #expect(didInsert)
        #expect(parts.node(withID: inserted.id)?.slotID == "secondary")

        let didMove = parts.moveNode(withID: moving.id, to: .inside(parent.id))
        #expect(didMove)
        #expect(parts.node(withID: moving.id)?.slotID == LoadedPartPackage.dropZoneSlotPrefix + "content")
    }
}
