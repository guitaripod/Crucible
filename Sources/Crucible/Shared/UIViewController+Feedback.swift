import CrucibleCore
import UIKit

extension UIViewController {
    /// Opens a message to me that begins with `words`: on the bug board, or as a new issue on GitHub in a build without one.
    func tellMarcus(_ words: String) {
        if let door = BugBoardDoor.current {
            door.write(self, words)
        } else if let url = BugBoardDoor.issueURL(writing: words) {
            UIApplication.shared.open(url)
        }
    }
}
