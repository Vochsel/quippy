import SwiftUI
import UIKit

/// DESIGN.md §9: name, colour swatch (from the server), notifications, server, sign out.
struct ProfileView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var name = ""
    @State private var saving = false
    @State private var confirmSignOut = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var changed: Bool { !trimmed.isEmpty && trimmed != app.me?.name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    VStack(spacing: Theme.Spacing.m) {
                        if let me = app.me {
                            Avatar(user: me, size: 88)
                        }
                        Text(app.me?.name ?? "You")
                            .font(Theme.Fonts.title)
                            .foregroundStyle(Theme.text)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Spacing.s)

                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        Text("Name").font(Theme.Fonts.captionBold).foregroundStyle(Theme.muted)
                        HStack(spacing: Theme.Spacing.s) {
                            TextField("What do your mates call you?", text: $name)
                                .textInputAutocapitalization(.words)
                                .submitLabel(.done)
                                .onSubmit(saveName)
                                .shoutField()
                            if changed {
                                Button(action: saveName) {
                                    if saving { ProgressView() } else { Text("Save") }
                                }
                                .buttonStyle(.shoutCapsuleFilled)
                                .disabled(saving)
                            }
                        }
                        HStack {
                            Text("Colour").font(Theme.Fonts.bodySmall).foregroundStyle(Theme.text)
                            Spacer()
                            Circle()
                                .fill(Color(hexString: app.me?.color))
                                .frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                            Text(app.me?.color.uppercased() ?? "")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                        }
                        Text("Your colour is picked by the server so everyone sees the same one.")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    .card()

                    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                        Toggle(isOn: Binding(get: { app.push.enabled }, set: { app.push.setEnabled($0) })) {
                            Label("Notifications", systemImage: "bell.badge")
                                .foregroundStyle(Theme.text)
                        }
                        .tint(Theme.accent)
                        if app.push.deniedBySystem && app.push.enabled {
                            HStack {
                                Text("Notifications are off in iOS Settings.")
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(Theme.bad)
                                Spacer()
                                Button("Open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                                }
                                .font(Theme.Fonts.captionBold)
                            }
                        }
                    }
                    .card()

                    NavigationLink {
                        ServerSettingsView()
                    } label: {
                        HStack {
                            Label("Server", systemImage: "server.rack").foregroundStyle(Theme.text)
                            Spacer()
                            Text(app.baseURL)
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                        }
                        .card()
                    }
                    .buttonStyle(.plain)

                    VStack(spacing: Theme.Spacing.s) {
                        Button(role: .destructive) { confirmSignOut = true } label: {
                            Text("Sign out").frame(maxWidth: .infinity)
                        }
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.bad)
                        .padding(.vertical, Theme.Spacing.m)
                        .card()
                        Text("Shout \(Bundle.main.shortVersion) · test build")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(Theme.Spacing.l)
            }
            .shoutBackground()
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .alert("Sign out?", isPresented: $confirmSignOut) {
                Button("Cancel", role: .cancel) {}
                Button("Sign out", role: .destructive) {
                    dismiss()
                    app.signOut()
                }
            } message: {
                Text("There's no account recovery in this test build. Signing out forgets you on this phone for good — you'll come back as a new person and need invites again.")
            }
            .onAppear { name = app.me?.name ?? "" }
            .task { await app.push.refreshStatus() }
        }
    }

    private func saveName() {
        guard changed, !saving else { return }
        saving = true
        Task {
            do {
                try await app.updateName(String(trimmed.prefix(40)))
                Haptics.success()
                ToastCenter.shared.show("Saved", style: .good)
            } catch {
                Haptics.error()
                ToastCenter.shared.show(error.userMessage, style: .bad)
            }
            saving = false
        }
    }
}

/// Settings → Server (base URL). Used from Welcome and Profile.
struct ServerSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var status: String?
    @State private var statusOK = false
    @State private var testing = false
    @State private var confirmChange = false

    private var normalized: String? { ServerConfig.normalize(text) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                Text("Where your Shout server lives. For local dev use your computer's LAN address, e.g. http://192.168.1.20:8787.")
                    .font(Theme.Fonts.bodySmall)
                    .foregroundStyle(Theme.muted)
                TextField(ServerConfig.defaultBaseURL, text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .shoutField()
                if text.isEmpty == false, normalized == nil {
                    Text("That doesn't look like an http(s) address.").font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
                }
                if let status {
                    Label(status, systemImage: statusOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(statusOK ? Theme.good : Theme.bad)
                }
                HStack(spacing: Theme.Spacing.s) {
                    Button(action: test) {
                        HStack(spacing: 6) {
                            if testing { ProgressView().controlSize(.small) }
                            Text("Test")
                        }
                    }
                    .buttonStyle(.shoutCapsule)
                    .disabled(normalized == nil || testing)
                    Button("Use default") { text = ServerConfig.defaultBaseURL }
                        .buttonStyle(.shoutCapsule)
                    Spacer()
                }
                Button("Save") {
                    guard let normalized else { return }
                    if app.isSignedIn && normalized != app.baseURL { confirmChange = true } else { save(normalized) }
                }
                .buttonStyle(.shoutPrimary)
                .disabled(normalized == nil || normalized == app.baseURL)
                if app.isSignedIn {
                    Text("Your sign-in belongs to this server. Switching servers signs you out.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(Theme.Spacing.l)
        }
        .shoutBackground()
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { text = app.baseURL }
        .alert("Switch server?", isPresented: $confirmChange) {
            Button("Cancel", role: .cancel) {}
            Button("Switch and sign out", role: .destructive) { if let normalized { save(normalized) } }
        } message: {
            Text("You'll be signed out here. There's no account recovery in this test build.")
        }
    }

    private func test() {
        guard let normalized else { return }
        testing = true
        status = nil
        Task {
            do {
                try await APIClient(baseURL: normalized, token: nil).ping()
                statusOK = true
                status = "Reachable"
            } catch {
                statusOK = false
                status = error.userMessage
            }
            testing = false
        }
    }

    private func save(_ url: String) {
        app.setBaseURL(url)
        Haptics.success()
        dismiss()
    }
}

extension Bundle {
    var shortVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
