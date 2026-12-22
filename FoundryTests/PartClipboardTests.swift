import Foundation
import Testing
@testable import Foundry

@MainActor
struct PartClipboardTests {
    @Test
    func partsPastedOntoAnotherPageGetFreshIdentifiers() throws {
        let document = FoundryDocument()
        let editor = ProjectEditor(document: document, undoManager: nil)
        let sourcePageID = try #require(document.site.pages.first?.id)
        let targetPageID = editor.addPage()
        let partID = try #require(editor.insertPart(type: .paragraph, on: sourcePageID, placement: .end))
        let source = try #require(document.site.pages.first { $0.id == sourcePageID }?.parts.node(withID: partID))

        let pastedIDs = editor.pasteParts([source], on: targetPageID, placement: .end)

        let target = try #require(document.site.pages.first { $0.id == targetPageID })
        let pastedID = try #require(pastedIDs.first)
        #expect(pastedIDs.count == 1)
        #expect(pastedID != partID)
        #expect(target.parts.node(withID: pastedID) != nil)
        #expect(target.parts.node(withID: partID) == nil)
        #expect(document.site.pages.first { $0.id == sourcePageID }?.parts.node(withID: partID) != nil)
    }

    @Test
    func cutRemovesEverySelectedPartAsOneUndoableAction() throws {
        let document = FoundryDocument()
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let editor = ProjectEditor(document: document, undoManager: undoManager)
        let pageID = try #require(document.site.pages.first?.id)
        undoManager.beginUndoGrouping()
        let firstID = try #require(editor.insertPart(type: .paragraph, on: pageID, placement: .end))
        let secondID = try #require(editor.insertPart(type: .paragraph, on: pageID, placement: .end))
        undoManager.endUndoGrouping()

        undoManager.beginUndoGrouping()
        editor.removeParts(ids: [firstID, secondID], actionName: "Cut Parts")
        undoManager.endUndoGrouping()

        #expect(document.site.pages.first?.parts.node(withID: firstID) == nil)
        #expect(document.site.pages.first?.parts.node(withID: secondID) == nil)
        #expect(undoManager.undoActionName == "Cut Parts")

        undoManager.undo()

        #expect(document.site.pages.first?.parts.node(withID: firstID) != nil)
        #expect(document.site.pages.first?.parts.node(withID: secondID) != nil)
    }
}
