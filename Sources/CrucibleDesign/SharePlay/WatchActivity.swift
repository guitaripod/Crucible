import CrucibleCore
import GroupActivities
import UIKit

/// A title offered to the people in a call, as FaceTime and Messages show it.
struct WatchActivity: GroupActivity {
    static let activityIdentifier = "com.guitaripod.crucible.watch-together"
    private static let pictureWidth = 300

    let title: CalledTitle

    var metadata: GroupActivityMetadata {
        get async {
            var metadata = GroupActivityMetadata()
            metadata.type = .watchTogether
            metadata.title = title.name
            metadata.fallbackURL = title.page
            metadata.supportsContinuationOnTV = true
            metadata.previewImage = await picture()
            return metadata
        }
    }

    @MainActor
    private func picture() async -> CGImage? {
        guard let poster = title.poster else { return nil }
        return await ImageLoader.shared.loadImage(path: poster, width: Self.pictureWidth)?.cgImage
    }
}
