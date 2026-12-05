import Testing
@testable import Foundry

/// The Parts panel chooses a first type once, and a package reload never chooses one.
///
/// The bug this pins: switching to an editor, saving a manifest and switching back reloads the pack, which moves
/// the catalog's revision - and the panel used to fill an empty selection with the first type. A library selection
/// clears the canvas selection, so the part the reader was editing lost the Inspector for no reason of theirs.
struct PartLibraryCatalogSelectionTests {
    private let text = PartType(rawValue: "text")
    private let image = PartType(rawValue: "image")

    @Test
    func firstPopulationPicksTheFirstTypeOnce() {
        let first = PartLibraryCatalogSelection.afterCatalogChange(
            selected: nil, available: [text, image], hasChosenInitial: false)

        #expect(first.selection == text)
        #expect(first.hasChosenInitial)
    }

    @Test
    func aLaterRevisionNeverChoosesForTheReader() {
        // nothing selected, a first type already chosen earlier: the reload leaves it alone
        let later = PartLibraryCatalogSelection.afterCatalogChange(
            selected: nil, available: [text, image], hasChosenInitial: true)

        #expect(later.selection == nil)
        #expect(later.hasChosenInitial)
    }

    @Test
    func anEmptyListChoosesNothing() {
        let empty = PartLibraryCatalogSelection.afterCatalogChange(
            selected: nil, available: [], hasChosenInitial: false)

        #expect(empty.selection == nil)
        #expect(!empty.hasChosenInitial, "an empty list is not the moment a first type is chosen")
    }

    @Test
    func aSelectionStaysWhileItsTypeExists() {
        let kept = PartLibraryCatalogSelection.afterCatalogChange(
            selected: image, available: [text, image], hasChosenInitial: true)

        #expect(kept.selection == image)
    }

    @Test
    func aSelectionGoesWithItsTypeAndNothingReplacesIt() {
        // the pack that offered `image` was reloaded without it
        let gone = PartLibraryCatalogSelection.afterCatalogChange(
            selected: image, available: [text], hasChosenInitial: true)

        #expect(gone.selection == nil)
    }
}
