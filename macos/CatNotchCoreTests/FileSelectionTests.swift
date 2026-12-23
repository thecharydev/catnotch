import Foundation
import Testing
@testable import CatNotchCore

@Test func selectionClickModesMatchFinderBehavior() {
    let ids = ["a", "b", "c", "d", "e"]
    var state = FileSelectionState<String>()

    // Plain click selects single item
    state.click(id: "b", command: false, shift: false, orderedIDs: ids)
    #expect(state.selected == ["b"])
    #expect(state.anchor == "b")
    #expect(state.focused == "b")

    // Shift+Click selects consecutive range
    state.click(id: "d", command: false, shift: true, orderedIDs: ids)
    #expect(state.selected == ["b", "c", "d"])
    #expect(state.focused == "d")

    // Cmd+Click toggles individual item
    state.click(id: "a", command: true, shift: false, orderedIDs: ids)
    #expect(state.selected == ["a", "b", "c", "d"])
    state.click(id: "c", command: true, shift: false, orderedIDs: ids)
    #expect(state.selected == ["a", "b", "d"])

    // Right-click on selected preserves multi-selection
    state.rightClick(id: "b")
    #expect(state.selected == ["a", "b", "d"])
    #expect(state.focused == "b")

    // Right-click on unselected switches selection to that item
    state.rightClick(id: "e")
    #expect(state.selected == ["e"])
    #expect(state.focused == "e")

    state.clear()
    #expect(state.selected.isEmpty)
    #expect(state.focused == nil)
}

@Test func arrowNavigationAndShiftExtensionWorkInRowAndGrid() {
    let ids = ["1", "2", "3", "4", "5", "6"]
    var row = FileSelectionState<String>()

    // Horizontal row: right from empty selects first
    let r1 = row.navigate(direction: .right, extend: false, orderedIDs: ids, columns: 1, isHorizontalRow: true)
    #expect(r1)
    #expect(row.selected == ["1"])

    // Shift+Right extends selection
    let r2 = row.navigate(direction: .right, extend: true, orderedIDs: ids, columns: 1, isHorizontalRow: true)
    #expect(r2)
    #expect(row.selected == ["1", "2"])
    let r3 = row.navigate(direction: .right, extend: true, orderedIDs: ids, columns: 1, isHorizontalRow: true)
    #expect(r3)
    #expect(row.selected == ["1", "2", "3"])

    // Up/Down are no-ops in horizontal row
    let r4 = row.navigate(direction: .down, extend: false, orderedIDs: ids, columns: 1, isHorizontalRow: true)
    #expect(!r4)

    // Grid with 3 columns: Down moves by 3
    var grid = FileSelectionState<String>()
    grid.click(id: "2", command: false, shift: false, orderedIDs: ids)
    let g1 = grid.navigate(direction: .down, extend: false, orderedIDs: ids, columns: 3, isHorizontalRow: false)
    #expect(g1)
    #expect(grid.selected == ["5"])
    let g2 = grid.navigate(direction: .up, extend: true, orderedIDs: ids, columns: 3, isHorizontalRow: false)
    #expect(g2)
    #expect(grid.selected == ["2", "3", "4", "5"])
}

@Test func keyboardShortcutMappingCoversAllFinderCommands() {
    #expect(FilesKeyCommand.match(keyCode: 0x00, modifiers: [.command]) == .selectAll)
    #expect(FilesKeyCommand.match(keyCode: 0x08, modifiers: [.command]) == .copy)
    #expect(FilesKeyCommand.match(keyCode: 0x08, modifiers: [.command, .option]) == .copyPath)
    #expect(FilesKeyCommand.match(keyCode: 0x09, modifiers: [.command]) == .paste)
    #expect(FilesKeyCommand.match(keyCode: 0x1F, modifiers: [.command]) == .open)
    #expect(FilesKeyCommand.match(keyCode: 0x0F, modifiers: [.command]) == .revealInFinder)
    #expect(FilesKeyCommand.match(keyCode: 0x31, modifiers: []) == .quickLook)
    #expect(FilesKeyCommand.match(keyCode: 0x33, modifiers: []) == .removeFromShelf)
    #expect(FilesKeyCommand.match(keyCode: 0x33, modifiers: [.command]) == .moveToTrash)
    #expect(FilesKeyCommand.match(keyCode: 0x35, modifiers: []) == .escape)
    #expect(FilesKeyCommand.match(keyCode: 0x7B, modifiers: []) == .navigate(.left, extend: false))
    #expect(FilesKeyCommand.match(keyCode: 0x7C, modifiers: [.shift]) == .navigate(.right, extend: true))
    #expect(FilesKeyCommand.match(keyCode: 0x00, modifiers: [.control]) == nil)
}

@Test func toggleSelectAllSelectsAllAndDeselectsAll() {
    let ids = ["a", "b", "c"]
    var state = FileSelectionState<String>()
    #expect(!state.allSelected(ids))
    #expect(!state.allSelected([]))

    // Empty -> selects all
    state.toggleSelectAll(ids)
    #expect(state.selected == Set(ids))
    #expect(state.allSelected(ids))

    // All selected -> deselects all
    state.toggleSelectAll(ids)
    #expect(state.selected.isEmpty)
    #expect(state.anchor == nil)
    #expect(state.focused == nil)
    #expect(!state.allSelected(ids))

    // Partial selection -> selects all
    state.click(id: "b", command: false, shift: false, orderedIDs: ids)
    #expect(!state.allSelected(ids))
    state.toggleSelectAll(ids)
    #expect(state.selected == Set(ids))
}
