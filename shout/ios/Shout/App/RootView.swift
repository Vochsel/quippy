import SwiftUI

/// Welcome/onboarding until there's a token and the first group step is done; then Today.
struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if !app.isSignedIn || app.onboardingActive {
                OnboardingFlow()
                    .transition(.opacity)
            } else {
                MainView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: app.isSignedIn && !app.onboardingActive)
        .shoutBackground()
        .task { await app.launch() }
    }
}

/// The signed-in app: Today at the root, groups and spaces pushed on top.
struct MainView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            TodayView()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .group(let groupId):
                        GroupView(groupId: groupId)
                    case .space(let groupId, let spaceId):
                        SpaceView(groupId: groupId, spaceId: spaceId)
                    }
                }
        }
        .sheet(item: $app.sheet) { sheet in
            Group {
                switch sheet {
                case .profile:
                    ProfileView()
                case .newGroup:
                    NewGroupSheet(start: .choose)
                case .joinGroup(let code):
                    NewGroupSheet(start: .join(code: code))
                }
            }
            .environment(app)
        }
    }
}
