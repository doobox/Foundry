import Foundation

/// What the Parts panel selects when the catalog changes.
///
/// A package reload is not a user action. The catalog's revision moves whenever a pack is reloaded, which happens
/// every time the app becomes active with an edited pack - and choosing a type at that moment took the Inspector
/// off the part the reader had selected on the canvas, because a library selection clears the part selection.
///
/// So the first type is chosen **once**, when the list is first populated, and a later revision only retires a type
/// that is gone. It never chooses a replacement for a selection the reader did not make.
nonisolated enum PartLibraryCatalogSelection {
    /// - Parameters:
    ///   - selected: what the panel has selected now, if anything.
    ///   - available: the types the catalog offers, in the panel's order.
    ///   - hasChosenInitial: whether a first type has already been picked for this panel.
    /// - Returns: the selection to show, and the flag to carry forward.
    static func afterCatalogChange(
        selected: PartType?,
        available: [PartType],
        hasChosenInitial: Bool
    ) -> (selection: PartType?, hasChosenInitial: Bool) {
        // a selection the reader made stays while its type exists, and disappears with it
        if let selected {
            return (available.contains(selected) ? selected : nil, hasChosenInitial)
        }

        // an empty selection is only ever filled once, and only by a list that has something in it
        guard !hasChosenInitial, let first = available.first else { return (nil, hasChosenInitial) }

        return (first, true)
    }
}
