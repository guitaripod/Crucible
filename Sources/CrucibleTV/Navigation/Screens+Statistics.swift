import CrucibleStats
import UIKit

extension TVScreens {
    static func statistics(_ env: TVAppEnvironment, entry: StatsEntryPoint = .statistics) -> UIViewController {
        TVStatisticsViewController(environment: env, entry: entry)
    }
}
