import Foundation
import StillPointShared

struct IntentionStartRequest: Identifiable {
    let id = UUID()
    let ownerId: String
    let generation: Int
    let source: AppView
    let sourceTab: Int
    let target: AppView
}

extension AppViewModel {
    func prepareIntentionStart(target: AppView) {
        guard let ownerId = currentUser?.id, intentionStartRequest == nil else { return }
        intentionStartRequest = IntentionStartRequest(ownerId: ownerId, generation: authGeneration, source: currentView, sourceTab: selectedTab, target: target)
    }

    func isCurrentIntentionStart(_ request: IntentionStartRequest) -> Bool {
        guard intentionStartRequest?.id == request.id,
              currentUser?.id == request.ownerId, authGeneration == request.generation,
              currentView == request.source, selectedTab == request.sourceTab else { return false }
        // Offline cold starts can have an unknown credential owner. A known
        // different owner means another scene changed accounts before this one.
        let credentialOwner = CredentialOwner.shared.snapshot.accountId
        return credentialOwner == nil || credentialOwner == request.ownerId
    }

    func finishIntentionStart(_ request: IntentionStartRequest) {
        guard isCurrentIntentionStart(request) else { return }
        intentionStartRequest = nil
        currentView = request.target
    }
}
