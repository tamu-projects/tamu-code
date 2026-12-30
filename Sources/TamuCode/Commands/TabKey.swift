import SwiftUI

/// The number keys that lead to a tab by its place: 1 to 9 to the first nine, 0 to the tenth. With ⌘ to the files
/// of the project, with ⌥⌘ to the projects.
///
/// They are not commands (`CommandID`): twenty more of those would bury the others in the palette and in the
/// settings. A command the user gives one of these keys to has it (`KeyBindingStore.tabKey`).
enum TabKey: Equatable {
    case file(Int)
    case project(Int)

    /// nil for a key that is not one of them
    init?(_ binding: KeyBinding) {
        guard binding.key.count == 1, let digit = Int(binding.key) else { return nil }
        let place = (digit + 9) % 10
        switch binding.modifiers {
        case .command: self = .file(place)
        case [.command, .option]: self = .project(place)
        default: return nil
        }
    }

    /// nil past the tenth place
    var binding: KeyBinding? {
        func key(_ place: Int, _ modifiers: EventModifiers) -> KeyBinding? {
            (0..<10).contains(place) ? KeyBinding(String((place + 1) % 10), modifiers) : nil
        }
        return switch self {
        case .file(let place): key(place, .command)
        case .project(let place): key(place, [.command, .option])
        }
    }
}
