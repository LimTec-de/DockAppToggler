/// Reaction to the app's resident memory. Healthy apps with previews use 90–120 MB;
/// cleaning up at that level would discard the window cache and slow down hovering.
enum MemoryAction {
    case none, cleanup, aggressiveCleanup, restart

    init(residentMB: Double) {
        switch residentMB {
        case ...250: self = .none
        case ...400: self = .cleanup
        case ...700: self = .aggressiveCleanup
        default: self = .restart
        }
    }
}
