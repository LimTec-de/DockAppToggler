import Foundation
import Testing
@testable import DockAppToggler

struct TrayAttributionTests {
    @Test(arguments: [
        ("/Applications/DockAppToggler.app", true),
        ("/Applications/Utilities/DockAppToggler.app", true),
        ("/Users/me/Applications/DockAppToggler.app", false),
        ("/Users/me/project/.build/DockAppToggler.app", false),
    ])
    func hidingNeedsAnInstalledApp(path: String, isAttributable: Bool) {
        #expect(NativeTrayController.isAttributable(URL(fileURLWithPath: path)) == isAttributable)
    }
}
