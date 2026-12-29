/// Tracks this process's permission checks; confirmations never survive a relaunch.
@MainActor
struct PermissionWizardProgress {
    enum Stage: Equatable {
        case permission(Int)
        case restart
        case complete
    }

    private(set) var steps: [PermissionStep]
    private var grantedTitles: Set<String>
    private var confirmedTitles: Set<String> = []
    private var needsRestart = false
    private(set) var requestingIndex: Int?

    mutating func beginRequest(at index: Int) -> Bool {
        guard requestingIndex == nil, refresh() == .permission(index),
              steps[index].requestAccess != nil else { return false }
        requestingIndex = index
        return true
    }

    mutating func finishRequest() {
        requestingIndex = nil
    }

    init(steps: [PermissionStep]) {
        self.steps = steps
        grantedTitles = Set(steps.filter { $0.isGranted() }.map(\.title))
    }

    mutating func include(steps additionalSteps: [PermissionStep]) {
        for step in additionalSteps where !steps.contains(where: { $0.title == step.title }) {
            steps.append(step)
            if step.isGranted() { grantedTitles.insert(step.title) }
        }
    }

    mutating func refresh() -> Stage {
        if let requestingIndex { return .permission(requestingIndex) }
        let granted = steps.map { $0.isGranted() }
        for (index, step) in steps.enumerated() {
            if granted[index] {
                grantedTitles.insert(step.title)
            } else {
                grantedTitles.remove(step.title)
            }
        }

        if let index = steps.indices.first(where: {
            !granted[$0] && !confirmedTitles.contains(steps[$0].title)
        }) {
            return .permission(index)
        }
        return needsRestart ? .restart : .complete
    }

    /// Granted for this process or, after the pending relaunch, for the next one.
    func isDone(_ step: PermissionStep) -> Bool {
        step.isGranted() || confirmedTitles.contains(step.title)
    }

    /// A new process already sees this grant while the running one still does not.
    /// This advances setup to one relaunch instead of looping on the same pane.
    mutating func confirmGrant(at index: Int) {
        guard steps.indices.contains(index), steps[index].isGrantedAfterRestart != nil,
              !steps[index].isGranted() else { return }
        confirmedTitles.insert(steps[index].title)
        needsRestart = true
    }
}
