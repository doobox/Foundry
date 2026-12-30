import AppKit
import Testing
@testable import Foundry

@MainActor
struct FileMenuTests {
    @Test
    func theDocumentGroupsOpenItemTakesCommandO() throws {
        let menu = NSMenu()
        let open = NSMenuItem(
            title: "Open…",
            action: #selector(NSDocumentController.openDocument(_:)),
            keyEquivalent: ""
        )
        menu.addItem(open)
        let save = NSMenuItem(
            title: "Save",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "s"
        )
        let saveMask = save.keyEquivalentModifierMask
        menu.addItem(save)
        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.addItem(NSMenuItem(
            title: "Clear Menu",
            action: #selector(NSDocumentController.clearRecentDocuments(_:)),
            keyEquivalent: ""
        ))
        recent.submenu = recentMenu
        menu.addItem(recent)

        FoundryFileMenu.assignOpenDocumentShortcut(in: menu)

        #expect(open.keyEquivalent == "o")
        #expect(open.keyEquivalentModifierMask == [.command])
        #expect(save.keyEquivalent == "s")
        #expect(save.keyEquivalentModifierMask == saveMask)
        #expect(recentMenu.items.first?.keyEquivalent == "")
    }

    @Test
    func theFileMenuOffersOneOpenItemAndItTakesCommandO() throws {
        let mainMenu = try #require(NSApplication.shared.mainMenu)
        let fileMenu = try #require(mainMenu.items.first { $0.title == "File" }?.submenu)
        let openItems = fileMenu.items.filter { $0.title.hasPrefix("Open") && !$0.title.hasPrefix("Open Recent") }
        #expect(openItems.count == 1, "The File menu must offer one Open item, not a duplicate pair")
        let open = try #require(openItems.first)
        #expect(open.action == #selector(NSDocumentController.openDocument(_:)))
        #expect(open.keyEquivalent == "o")
        #expect(open.keyEquivalentModifierMask == [.command])
    }
}
