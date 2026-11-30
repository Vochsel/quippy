import SwiftUI

/// Space info → "View source": the pinned app's code (`GET …/spaces/:sid/source`), logic and
/// html, in a monospaced view that scrolls both ways. Apps are just apps: anyone can look.
struct AppSourceView: View {
    let store: GroupStore
    let space: Space

    enum File: String, CaseIterable, Identifiable {
        case logic, html
        var id: String { rawValue }
        var title: String { self == .logic ? "Logic" : "HTML" }
    }

    @Environment(AppModel.self) private var app
    @State private var source: AppSource?
    @State private var error: String?
    @State private var file: File = .logic

    private var currentText: String? {
        guard let source else { return nil }
        return file == .logic ? source.logic : source.html
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("File", selection: $file) {
                ForEach(File.allCases) { file in
                    Text(file.title).tag(file)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, Theme.Spacing.s)

            Group {
                if let text = currentText {
                    if text.isEmpty {
                        ErrorStateView(message: file == .logic ? "This app has no logic file." : "This app has no page.")
                    } else {
                        CodeView(text: text)
                            .id(file)
                    }
                } else if let error {
                    ErrorStateView(message: error) { Task { await load() } }
                } else {
                    LoadingStateView(text: "Fetching the code…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .shoutBackground()
        .navigationTitle(source?.version.map { "Source · v\($0)" } ?? "Source")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let text = currentText, !text.isEmpty {
                    Button {
                        Clipboard.copy(text, toast: "\(file.title) copied")
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel("Copy \(file.title)")
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        error = nil
        do {
            source = try await app.api.spaceSource(groupId: store.groupId, spaceId: space.id)
        } catch is CancellationError {
        } catch {
            if let api = error as? APIError, case .server(let status, _) = api, status == 404 {
                self.error = "This server doesn't share app source yet."
            } else {
                self.error = error.userMessage
            }
        }
    }
}

/// Monospaced code with line numbers; scrolls vertically and horizontally (no wrapping).
private struct CodeView: View {
    private let lines: [String]
    private let gutter: CGFloat

    init(text: String) {
        lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        gutter = CGFloat(String(lines.count).count) * 8 + 4
    }

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)")
                            .foregroundStyle(Theme.muted.opacity(0.7))
                            .frame(width: gutter, alignment: .trailing)
                        Text(line.isEmpty ? " " : line)
                            .foregroundStyle(Theme.text)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .fixedSize()
                }
            }
            .textSelection(.enabled)
            .padding(Theme.Spacing.m)
        }
        .background(Theme.surface)
        .overlay(alignment: .top) { Divider().overlay(Theme.border) }
    }
}
