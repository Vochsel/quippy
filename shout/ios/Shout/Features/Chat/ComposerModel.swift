import Observation
import PhotosUI
import SwiftUI

/// An action form to show: which space's tool.
struct ActionFormTarget: Identifiable, Hashable {
    let spaceId: String
    let tool: Tool
    var id: String { spaceId + "/" + tool.name }
}

/// A private AI answer in progress or done (DESIGN.md §6).
struct WhisperState: Identifiable {
    enum Phase {
        case thinking
        case answered(Whisper)
        case failed(String)
    }

    let id = UUID()
    let question: String
    var phase: Phase = .thinking
    var sharing = false
}

/// Composer state for one chat; survives the sheet switching between peek and half/full.
@Observable
@MainActor
final class ComposerModel {
    var text = ""
    var askMode = false
    var whisper: WhisperState?
    var formTarget: ActionFormTarget?
    var pickerShown = false
    var pickedItem: PhotosPickerItem?
    var uploadProgress: Double?
    var uploadLabel = "Uploading…"
    @ObservationIgnored var uploadTask: Task<Void, Never>?

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var showCommands: Bool { !askMode && text.hasPrefix("/") && !text.contains("\n") }
    /// The `@name` being typed (AGENT.md mentions), or nil.
    var mentionQuery: String? { askMode || showCommands ? nil : Mentions.activeQuery(in: text) }
    var commandQuery: String { String(text.dropFirst()).trimmingCharacters(in: .whitespaces).lowercased() }

    func cancelUpload() {
        uploadTask?.cancel()
        uploadTask = nil
        uploadProgress = nil
        pickedItem = nil
    }
}

/// A `/` command: a tool in a space.
struct CommandEntry: Identifiable {
    let space: Space
    let tool: Tool
    var id: String { space.id + "/" + tool.name }

    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return tool.name.lowercased().contains(query) || tool.title.lowercased().contains(query)
            || tool.description.lowercased().contains(query) || space.name.lowercased().contains(query)
    }
}
