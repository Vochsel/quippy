import SwiftUI

/// DESIGN.md §5 "Action form": a sheet generated from the tool's params schema.
/// Title = tool title, description below, one control per param, **Do it**.
/// Server errors (`ctx.fail` messages, validation) show inline.
struct ActionFormView: View {
    let store: GroupStore
    let spaceId: String
    let tool: Tool

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: JSONValue] = [:]
    @State private var problems: [String: String] = [:]
    @State private var serverError: String?
    @State private var busy = false
    @State private var uploading: Set<String> = []
    @State private var prepared = false

    private var schema: ParamSchema { ParamSchema(tool.params) }
    private var space: Space? { store.space(spaceId) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        HStack(spacing: Theme.Spacing.s) {
                            ToolIcon(icon: tool.icon, size: 18)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 40, height: 40)
                                .background(Theme.accent.opacity(0.1), in: Circle())
                            if let space {
                                Text("\(space.emoji) \(space.name)")
                                    .font(Theme.Fonts.captionBold)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        Text(tool.title)
                            .font(Theme.Fonts.title)
                            .foregroundStyle(Theme.text)
                        if !tool.description.isEmpty {
                            Text(tool.description)
                                .font(Theme.Fonts.bodySmall)
                                .foregroundStyle(Theme.muted)
                        }
                    }

                    ForEach(schema.properties) { property in
                        SchemaFieldView(
                            property: property,
                            value: binding(for: property.key),
                            problem: problems[property.key],
                            store: store,
                            uploading: Binding(
                                get: { uploading.contains(property.key) },
                                set: { isUploading in
                                    if isUploading { uploading.insert(property.key) } else { uploading.remove(property.key) }
                                }
                            )
                        )
                    }

                    if let serverError {
                        Label(serverError, systemImage: "exclamationmark.circle.fill")
                            .font(Theme.Fonts.bodySmall)
                            .foregroundStyle(Theme.bad)
                            .padding(Theme.Spacing.m)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.bad.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
                            .transition(.opacity)
                    }
                }
                .padding(Theme.Spacing.l)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button(action: submit) {
                    HStack {
                        if busy { ProgressView().tint(Theme.accentText) }
                        Text("Do it")
                    }
                }
                .buttonStyle(.shoutPrimary)
                .disabled(busy || !uploading.isEmpty)
                .padding(Theme.Spacing.l)
                .background(Theme.bg)
            }
            .shoutBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents(schema.properties.count <= 2 ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        .onAppear {
            guard !prepared else { return }
            prepared = true
            values = schema.initialValues(me: store.me?.id)
        }
    }

    private func binding(for key: String) -> Binding<JSONValue> {
        Binding(
            get: { values[key] ?? .null },
            set: { newValue in
                values[key] = newValue
                problems[key] = nil
                serverError = nil
            }
        )
    }

    private func submit() {
        let found = schema.validate(values)
        guard found.isEmpty else {
            withAnimation { problems = found }
            Haptics.error()
            return
        }
        busy = true
        serverError = nil
        let params = schema.params(from: values)
        Task {
            do {
                try await store.act(tool.name, params: params, in: spaceId)
                Haptics.success()
                ToastCenter.shared.done()
                dismiss()
            } catch {
                Haptics.error()
                withAnimation { serverError = error.userMessage }
            }
            busy = false
        }
    }
}
