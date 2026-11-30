import SwiftUI

/// Welcome → name → create or join → invite card → the group.
struct OnboardingFlow: View {
    enum Step: Hashable {
        case choose
        case create
        case join
        case invite(GroupSummary)
    }

    @Environment(AppModel.self) private var app
    @State private var path: [Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView {
                path = app.pendingJoinCode == nil ? [.choose] : [.choose, .join]
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .choose:
                    GroupChoiceView(
                        name: app.me?.name ?? "",
                        onCreate: { path.append(.create) },
                        onJoin: { path.append(.join) },
                        onSkip: { app.finishOnboarding(openGroup: nil) }
                    )
                    .navigationBarBackButtonHidden()
                case .create:
                    CreateGroupView { group in path.append(.invite(group)) }
                case .join:
                    JoinGroupView(initialCode: app.pendingJoinCode) { group in
                        app.pendingJoinCode = nil
                        ToastCenter.shared.show("Joined \(group.emoji) \(group.name)", style: .good)
                        app.finishOnboarding(openGroup: group.id)
                    }
                case .invite(let group):
                    InviteCardView(group: group) { app.finishOnboarding(openGroup: group.id) }
                        .navigationBarBackButtonHidden()
                }
            }
        }
        .onAppear {
            // Relaunched mid-onboarding with a token: skip the name step.
            if app.isSignedIn, path.isEmpty { path = [.choose] }
        }
        .onChange(of: app.pendingJoinCode) { _, code in
            if code != nil, app.isSignedIn, path.last != .join { path.append(.join) }
        }
    }
}

/// Plus button on Today: the same create/join steps in a sheet.
struct NewGroupSheet: View {
    enum Start { case choose, join(code: String?) }
    enum Step: Hashable { case create, join, invite(GroupSummary) }

    let start: Start
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            root
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .create:
                        CreateGroupView { group in path.append(.invite(group)) }
                    case .join:
                        JoinGroupView(initialCode: nil, onJoined: joined)
                    case .invite(let group):
                        InviteCardView(group: group) { open(group) }
                            .navigationBarBackButtonHidden()
                    }
                }
        }
        .shoutBackground()
    }

    @ViewBuilder
    private var root: some View {
        switch start {
        case .choose:
            GroupChoiceView(name: nil, onCreate: { path.append(.create) }, onJoin: { path.append(.join) }, onSkip: nil)
        case .join(let code):
            JoinGroupView(initialCode: code, onJoined: joined)
        }
    }

    private func joined(_ group: GroupSummary) {
        ToastCenter.shared.show("Joined \(group.emoji) \(group.name)", style: .good)
        open(group)
    }

    private func open(_ group: GroupSummary) {
        Task { await app.refreshHome() }
        app.openGroup(group.id)
        dismiss()
    }
}
