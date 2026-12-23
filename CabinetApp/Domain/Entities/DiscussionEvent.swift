import Foundation

enum DiscussionEvent: Sendable {
    case phaseChanged(DiscussionPhase)
    case turnStarted(Turn)
    case turnCompleted(Turn)
    case turnFailed(Turn, NetworkError)
    case disagreementsIdentified([Disagreement])
    case hostDirective(String?)
    case summaryParsed(StructuredResult)
    case paused
    case resumed
    case terminated(reason: String)
    case finished(SessionSnapshot)
}
