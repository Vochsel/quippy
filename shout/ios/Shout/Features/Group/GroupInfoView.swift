import SwiftUI

/// Group info: members with presence dots, invite code + share, time zone, rename, leave.
struct GroupInfoView: View {
    let store: GroupStore

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var name = ""
    @State private var emoji = ""
    @State private var showLeave = false

    private var group: ShoutGroup? { store.group }
    private var sortedMembers: [Member] {
        store.members.sorted { lhs, rhs in
            let lOnline = store.online.contains(lhs.id), rOnline = store.online.contains(rhs.id)
            if lOnline != rOnline { return lOnline }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    header
                    if let group, !group.inviteCode.isEmpty {
                        VStack(spacing: Theme.Spacing.m) {
                            Text("Invite code").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                            InviteCodeBlock(code: group.inviteCode)
                            ShareLink(item: InviteText.make(name: group.name, emoji: group.emoji, code: group.inviteCode, base: app.baseURL)) {
                                Label("Share invite", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.shoutCapsuleFilled)
                        }
                        .frame(maxWidth: .infinity)
                        .card()
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        SectionHeader(title: "Members", trailing: "\(store.online.count) online")
                        VStack(spacing: 0) {
                            ForEach(sortedMembers) { member in
                                HStack(spacing: Theme.Spacing.m) {
                                    Avatar(member: member, size: 38)
                                        .overlay(alignment: .bottomTrailing) {
                                            Circle()
                                                .fill(store.online.contains(member.id) ? Theme.good : Theme.border)
                                                .frame(width: 12, height: 12)
                                                .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
                                        }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(member.name + (store.isMe(member.id) ? " (you)" : ""))
                                            .font(Theme.Fonts.headline)
                                            .foregroundStyle(Theme.text)
                                        Text(store.online.contains(member.id) ? "Online" : "Joined \(Formatting.dayLabel(Formatting.date(ms: member.joinedAt)))")
                                            .font(Theme.Fonts.caption)
                                            .foregroundStyle(Theme.muted)
                                    }
                                    Spacer()
                                    if member.isOwner {
                                        Text("Owner")
                                            .font(Theme.Fonts.captionBold)
                                            .foregroundStyle(Theme.accent)
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(Theme.accent.opacity(0.12), in: Capsule())
                                    }
                                }
                                .padding(.vertical, 10)
                                if member.id != sortedMembers.last?.id { Divider().overlay(Theme.border) }
                            }
                        }
                        .card(padding: Theme.Spacing.m)
                    }

                    if let group {
                        NavigationLink {
                            TimeZonePicker(current: group.tz) { tz in
                                Task {
                                    do { try await store.updateGroup(tz: tz) } catch { ToastCenter.shared.show(error.userMessage, style: .bad) }
                                }
                            }
                        } label: {
                            HStack {
                                Label("Time zone", systemImage: "globe")
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Text(group.tz.replacingOccurrences(of: "_", with: " "))
                                    .foregroundStyle(Theme.muted)
                                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                            }
                            .font(Theme.Fonts.bodySmall)
                            .card()
                        }
                        .buttonStyle(.plain)
                    }

                    Button(role: .destructive) { showLeave = true } label: {
                        Text("Leave group").frame(maxWidth: .infinity)
                    }
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.bad)
                    .padding(.vertical, Theme.Spacing.m)
                    .card()
                }
                .padding(Theme.Spacing.l)
            }
            .shoutBackground()
            .navigationTitle("Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button(editing ? "Save" : "Edit") { editing ? save() : startEditing() }
                }
            }
            .confirmationDialog("Leave \(group?.name ?? "this group")?", isPresented: $showLeave, titleVisibility: .visible) {
                Button("Leave group", role: .destructive) { leave() }
            } message: {
                Text("You'll need a new invite code to come back.")
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        VStack(spacing: Theme.Spacing.s) {
            if editing {
                TextField("🍻", text: $emoji)
                    .font(.system(size: 52))
                    .multilineTextAlignment(.center)
                    .frame(width: 90)
                    .onChange(of: emoji) { _, value in
                        if let first = value.firstEmoji, first != value { emoji = first }
                    }
                TextField("Group name", text: $name)
                    .font(Theme.Fonts.title)
                    .multilineTextAlignment(.center)
                    .shoutField()
            } else {
                Text(group?.emoji ?? "💬").font(.system(size: 52))
                Text(group?.name ?? "Group")
                    .font(Theme.Fonts.title)
                    .foregroundStyle(Theme.text)
                Text("\(store.members.count) members")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func startEditing() {
        name = group?.name ?? ""
        emoji = group?.emoji ?? ""
        editing = true
    }

    private func save() {
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newEmoji = emoji.firstEmoji
        editing = false
        Task {
            do {
                try await store.updateGroup(name: newName.isEmpty ? nil : newName, emoji: newEmoji)
                Haptics.success()
                await app.refreshHome()
            } catch {
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }

    /// PROTOCOL.md has no leave endpoint yet; we try `POST /api/groups/:gid/leave` and
    /// explain if the server doesn't support it.
    private func leave() {
        Task {
            do {
                try await app.api.post("/api/groups/\(store.groupId)/leave")
                store.stop()
                dismiss()
                app.path = []
                await app.refreshHome()
                ToastCenter.shared.show("You left \(group?.name ?? "the group")")
            } catch let error as APIError {
                if case .server(let status, _) = error, status == 404 || status == 405 {
                    ToastCenter.shared.show("This server doesn't support leaving groups yet.", style: .bad, duration: 2.6)
                } else {
                    ToastCenter.shared.show(error.userMessage, style: .bad)
                }
            } catch {
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
        }
    }
}

/// Searchable list of IANA time zones.
struct TimeZonePicker: View {
    let current: String
    var onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var zones: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers
        guard !query.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(query.replacingOccurrences(of: " ", with: "_")) }
    }

    var body: some View {
        List(zones, id: \.self) { zone in
            Button {
                onPick(zone)
                dismiss()
            } label: {
                HStack {
                    Text(zone.replacingOccurrences(of: "_", with: " ")).foregroundStyle(Theme.text)
                    Spacer()
                    if zone == current { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
            }
        }
        .searchable(text: $query, prompt: "Search time zones")
        .navigationTitle("Time zone")
        .navigationBarTitleDisplayMode(.inline)
    }
}
