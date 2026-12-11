import CrucibleCore
import UIKit

extension TVScreens {
    /// A cast or crew member's page, with the rest of the title's people beside them.
    static func person(_ env: TVAppEnvironment, person: PlexRole, castmates: [PlexRole], fromTitle: String?) -> UIViewController {
        TVPersonViewController(env: env, seed: PersonSeed(role: person, castmates: castmates, fromTitle: fromTitle))
    }
}
