import SwiftUI

/// DESIGN.md §8: the MCP endpoint, your token (masked, Copy), the Claude Code command
/// (Copy), and this space's tools with their schemas.
struct AgentView: View {
    let store: GroupStore
    let space: Space

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var tools: [Tool] = []
    @State private var loading = true
    @State private var error: String?
    @State private var revealToken = false

    private var endpoint: String { app.baseURL + "/mcp" }
    private var token: String { app.token ?? "" }
    private var maskedToken: String {
        guard token.count > 8 else { return String(repeating: "•", count: token.count) }
        return String(repeating: "•", count: 12) + token.suffix(6)
    }
    private func command(token: String) -> String {
        "claude mcp add --transport http shout \(endpoint) --header \"Authorization: Bearer \(token)\""
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("Use \(space.emoji) \(space.name) with an agent")
                            .font(Theme.Fonts.title)
                            .foregroundStyle(Theme.text)
                        Text("Everything you can do here is an action, so an agent (Claude Code, or anything that speaks MCP or HTTP) can read the chat and run the same actions as you.")
                            .font(Theme.Fonts.bodySmall)
                            .foregroundStyle(Theme.muted)
                    }

                    CopyField(label: "MCP endpoint", value: endpoint, display: endpoint)

                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("Your token").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        HStack(spacing: Theme.Spacing.s) {
                            Text(revealToken ? token : maskedToken)
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundStyle(Theme.text)
                                .lineLimit(revealToken ? nil : 1)
                                .textSelection(.enabled)
                            Spacer()
                            Button { revealToken.toggle() } label: {
                                Image(systemName: revealToken ? "eye.slash" : "eye")
                            }
                            .accessibilityLabel(revealToken ? "Hide token" : "Show token")
                            Button { Clipboard.copy(token, toast: "Token copied") } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .accessibilityLabel("Copy token")
                        }
                        .shoutField()
                        Text("It's you: anyone with it can act as you in all your groups. There's no recovery if you lose it.")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        HStack {
                            Text("Claude Code").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                            Spacer()
                            Button { Clipboard.copy(command(token: token), toast: "Command copied") } label: {
                                Label("Copy", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.shoutCapsule)
                        }
                        Text(command(token: revealToken ? token : maskedToken))
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Theme.text)
                            .padding(Theme.Spacing.m)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
                            .textSelection(.enabled)
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Text("IDs for MCP tools").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        CopyField(label: "group_id", value: store.groupId, display: store.groupId, compact: true)
                        CopyField(label: "space_id", value: space.id, display: space.id, compact: true)
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        SectionHeader(title: "Tools", trailing: loading ? nil : "\(tools.count)")
                        if loading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else if tools.isEmpty {
                            Text(space.app == nil ? "This is a plain chat — agents can still read_messages and send_message." : "No tools.")
                                .font(Theme.Fonts.bodySmall)
                                .foregroundStyle(Theme.muted)
                        } else {
                            ForEach(tools) { tool in ToolSchemaRow(tool: tool) }
                        }
                        if let error {
                            Text(error).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Plain HTTP").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        Text("GET \(app.baseURL)/api/groups/\(store.groupId)/spaces/\(space.id)/tools\nPOST …/act  {\"action\", \"params\"}\nGET/POST …/messages")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .textSelection(.enabled)
                    }
                }
                .padding(Theme.Spacing.l)
            }
            .shoutBackground()
            .navigationTitle("Use with an agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        do {
            tools = try await app.api.tools(groupId: store.groupId, spaceId: space.id).tools
            error = nil
        } catch {
            tools = space.tools
            self.error = tools.isEmpty ? error.userMessage : nil
        }
        loading = false
    }
}

private struct CopyField: View {
    let label: String
    let value: String
    let display: String
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : Theme.Spacing.s) {
            if !compact {
                Text(label).font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
            }
            HStack {
                if compact {
                    Text(label).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.muted)
                }
                Text(display)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button { Clipboard.copy(value) } label: { Image(systemName: "doc.on.doc") }
                    .accessibilityLabel("Copy \(label)")
            }
            .shoutField()
        }
    }
}

/// A tool with its JSON Schema, expandable.
private struct ToolSchemaRow: View {
    let tool: Tool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: Theme.Spacing.m) {
                    ToolIcon(icon: tool.icon, size: 14)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30, height: 30)
                        .background(Theme.accent.opacity(0.1), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(tool.name).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                            if tool.system {
                                Text("system").font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Theme.surface2, in: Capsule())
                            }
                        }
                        Text(tool.description.isEmpty ? tool.title : tool.description)
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .foregroundStyle(Theme.muted)
                }
            }
            .buttonStyle(.plain)

            if expanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(tool.params.serialized(pretty: true))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .padding(Theme.Spacing.m)
                }
                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
                .transition(.opacity)
            }
        }
        .card(padding: Theme.Spacing.m)
    }
}
