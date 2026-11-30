import Foundation
import Observation

enum Route: Hashable {
    case group(String)
    case space(String, String)
}

enum RootSheet: Identifiable, Equatable {
    case profile
    case newGroup
    case joinGroup(code: String?)

    var id: String {
        switch self {
        case .profile: return "profile"
        case .newGroup: return "new"
        case .joinGroup(let code): return "join-\(code ?? "")"
        }
    }
}

struct SpaceRef: Hashable {
    let groupId: String
    let spaceId: String
}

/// App-wide state: who I am, the Today data, navigation, and one live store per open group.
@Observable
@MainActor
final class AppModel {
    static let shared = AppModel()

    private(set) var baseURL: String
    private(set) var token: String?
    var me: User?
    var attention: [Attention] = []
    var homeGroups: [GroupSummary] = []
    var homeLoaded = false
    var homeError: String?
    /// Set when the server rejects our token (e.g. pointed at a different server).
    var authProblem: String?
    var path: [Route] = []
    var sheet: RootSheet?
    /// True from registering until the create/join step is done.
    var onboardingActive = false
    /// An invite code from a link that arrived before we could use it.
    var pendingJoinCode: String?
    /// The space currently on screen; push banners for it are suppressed.
    var visibleSpace: SpaceRef?
    var mutedSpaces: Set<String> {
        didSet { UserDefaults.standard.set(Array(mutedSpaces), forKey: Self.mutedKey) }
    }

    let push: PushManager
    @ObservationIgnored private var stores: [String: GroupStore] = [:]

    private static let tokenAccount = "token"
    private static let mutedKey = "shout.muted"

    init() {
        baseURL = ServerConfig.stored
        token = Keychain.string(for: Self.tokenAccount)
        mutedSpaces = Set(UserDefaults.standard.stringArray(forKey: Self.mutedKey) ?? [])
        push = PushManager()
        push.app = self
    }

    var isSignedIn: Bool { token != nil }
    var api: APIClient { APIClient(baseURL: baseURL, token: token) }

    // MARK: Session

    func register(name: String) async throws {
        let result = try await api.register(name: name)
        Keychain.set(result.token, for: Self.tokenAccount)
        onboardingActive = true
        me = result.user
        token = result.token
        authProblem = nil
        push.upload()
    }

    func finishOnboarding(openGroup groupId: String?) {
        onboardingActive = false
        Task { await refreshHome() }
        push.requestAuthorization()
        if let groupId { path = [.group(groupId)] }
    }

    /// Forget the token. There is no account recovery in this test build.
    func signOut() {
        push.forgetDevice(using: api)
        for store in stores.values { store.stop() }
        stores.removeAll()
        Keychain.set(nil, for: Self.tokenAccount)
        token = nil
        me = nil
        attention = []
        homeGroups = []
        homeLoaded = false
        homeError = nil
        authProblem = nil
        path = []
        sheet = nil
        onboardingActive = false
    }

    /// Changing server while signed in signs you out (tokens belong to one server).
    func setBaseURL(_ url: String) {
        guard url != baseURL else { return }
        if isSignedIn { signOut() }
        baseURL = url
        ServerConfig.stored = url
    }

    // MARK: Data

    func launch() async {
        guard isSignedIn else { return }
        async let me: Void = refreshMe()
        async let home: Void = refreshHome()
        _ = await (me, home)
        push.registerIfAuthorized()
    }

    func refreshMe() async {
        guard isSignedIn else { return }
        do {
            me = try await api.me().user
        } catch let error as APIError where error.isUnauthorized {
            authProblem = error.userMessage
        } catch {}
    }

    func refreshHome() async {
        guard isSignedIn else { return }
        do {
            let home = try await api.home()
            attention = home.attention
            homeGroups = home.groups
            homeLoaded = true
            homeError = nil
            authProblem = nil
        } catch is CancellationError {
        } catch let error as APIError where error.isUnauthorized {
            authProblem = error.userMessage
            homeLoaded = true
        } catch {
            homeError = error.userMessage
            homeLoaded = true
        }
    }

    func updateName(_ name: String) async throws {
        me = try await api.updateMe(name: name)
    }

    func summary(for groupId: String) -> GroupSummary? { homeGroups.first { $0.id == groupId } }

    // MARK: Live stores

    func store(for groupId: String) -> GroupStore {
        if let existing = stores[groupId] { return existing }
        let store = GroupStore(
            groupId: groupId,
            api: { [unowned self] in self.api },
            socketURL: { [unowned self] in
                guard let token = self.token else { return nil }
                return ServerConfig.socketURL(base: self.baseURL, groupId: groupId, token: token)
            }
        )
        stores[groupId] = store
        return store
    }

    /// Leave a group: the server drops me, we close its socket and go back to Today.
    func leave(groupId: String) async throws {
        try await api.leaveGroup(groupId: groupId)
        stores.removeValue(forKey: groupId)?.stop()
        path = []
        homeGroups.removeAll { $0.id == groupId }
        attention.removeAll { $0.groupId == groupId }
        await refreshHome()
    }

    func didBecomeActive() {
        guard isSignedIn else { return }
        for store in stores.values { store.resume() }
        Task { await refreshHome() }
    }

    /// iOS suspends sockets in the background anyway; closing them means the server
    /// sends pushes for new messages instead.
    func didEnterBackground() {
        for store in stores.values { store.stop() }
    }

    // MARK: Navigation

    func openGroup(_ groupId: String) {
        sheet = nil
        path = [.group(groupId)]
    }

    func openSpace(groupId: String, spaceId: String) {
        sheet = nil
        path = [.group(groupId), .space(groupId, spaceId)]
    }

    /// Root sheets can't present over a space's chat sheet, so pop to Today first.
    func presentRootSheet(_ next: RootSheet) {
        guard !path.isEmpty else { sheet = next; return }
        path = []
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            sheet = next
        }
    }

    func handle(url: URL) {
        guard let link = DeepLink(url: url) else { return }
        handle(link)
    }

    func handle(_ link: DeepLink) {
        switch link {
        case .join(let code):
            guard isSignedIn, !onboardingActive else {
                pendingJoinCode = code
                return
            }
            presentRootSheet(.joinGroup(code: code))
        case .space(let groupId, let spaceId):
            guard isSignedIn, !onboardingActive else { return }
            openSpace(groupId: groupId, spaceId: spaceId)
        case .group(let groupId):
            guard isSignedIn, !onboardingActive else { return }
            openGroup(groupId)
        }
    }

    // MARK: Push

    func openFromPush(groupId: String?, spaceId: String?) {
        Task { await refreshHome() }
        guard let groupId, isSignedIn, !onboardingActive else { return }
        if let spaceId { openSpace(groupId: groupId, spaceId: spaceId) } else { openGroup(groupId) }
    }

    func shouldPresentBanner(groupId: String?, spaceId: String?) -> Bool {
        if let spaceId, mutedSpaces.contains(spaceId) { return false }
        if let groupId, let spaceId, visibleSpace == SpaceRef(groupId: groupId, spaceId: spaceId) { return false }
        return true
    }

    func isMuted(_ spaceId: String) -> Bool { mutedSpaces.contains(spaceId) }

    /// Mutes pushes for a space: on the server (`POST …/spaces/:sid/mute`) and locally
    /// (foreground banners).
    func toggleMute(groupId: String, spaceId: String) {
        let muted = !mutedSpaces.contains(spaceId)
        if muted { mutedSpaces.insert(spaceId) } else { mutedSpaces.remove(spaceId) }
        let api = self.api
        Task { try? await api.setMuted(groupId: groupId, spaceId: spaceId, muted: muted) }
    }
}
