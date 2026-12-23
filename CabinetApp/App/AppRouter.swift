import Foundation

@MainActor
@Observable
final class AppRouter {
    enum Tab: Hashable {
        case launch
        case history
        case members
        case settings
    }

    var selectedTab: Tab = .launch
    var activeSessionID: UUID?
    var showLiveView = false
    var detailSessionID: UUID?

    func presentLive(sessionID: UUID) {
        activeSessionID = sessionID
        showLiveView = true
    }

    func presentDetail(sessionID: UUID) {
        detailSessionID = sessionID
    }
}
