import Foundation

struct ApplicationState {
    enum Phase {
        case restoring(pendingWindows: Int)
        case running
        case quitting
    }

    private(set) var phase: Phase = .restoring(pendingWindows: 0)
    private(set) var environment: LoadedEnvironment?
    private(set) var windowOrder: [UUID] = []
    private(set) var saveGeneration = 0

    var isRestoring: Bool {
        if case .restoring = phase { return true }
        return false
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var isQuitting: Bool {
        if case .quitting = phase { return true }
        return false
    }

    func requestingWindow() -> (ApplicationState, Bool) {
        var next = self
        switch phase {
        case .restoring(let pending): next.phase = .restoring(pendingWindows: pending + 1); return (next, false)
        case .running: return (self, true)
        case .quitting: return (self, false)
        }
    }

    func finishingRestoration() -> (ApplicationState, Int)? {
        guard case .restoring(let pending) = phase else { return nil }
        var next = self
        next.phase = .running
        return (next, pending)
    }

    func settingEnvironment(_ value: LoadedEnvironment) -> ApplicationState? {
        if case .quitting = phase { return nil }
        var next = self
        next.environment = value
        return next
    }

    func beginningTermination() -> (ApplicationState, Bool)? {
        if case .quitting = phase { return nil }
        let shouldSave = isRunning
        var next = self
        next.phase = .quitting
        return (next, shouldSave)
    }

    func focusingWindow(_ id: UUID) -> ApplicationState {
        var next = self
        next.windowOrder.removeAll { $0 == id }
        next.windowOrder.append(id)
        return next
    }

    func removingWindow(_ id: UUID) -> ApplicationState {
        var next = self
        next.windowOrder.removeAll { $0 == id }
        return next
    }

    func schedulingSave() -> ApplicationState? {
        guard isRunning else { return nil }
        var next = self
        next.saveGeneration += 1
        return next
    }

    func shouldSave(generation: Int) -> Bool {
        isRunning && saveGeneration == generation
    }
}
