import Kiln

/// The colours that mark a destination as the service it is: a library is Plex's gold, the web is YouTube's red, Live TV
/// is red and a download is green, so a sidebar row is told apart by its mark before its name is read. A destination
/// that stands for the app itself, Home or Search or You, keeps the label colour.
public enum Brand {
    public static let plex = Color(hex: 0xE5A00D)
    public static let youtube = Color(hex: 0xFF0000)
    public static let live = Color(hex: 0xE50914)
    public static let downloads = Color(hex: 0x30D158)
    /// Seerr's indigo, for the request queue.
    public static let seerr = Color(hex: 0x6366F1)
    /// Trakt's purple, for the Discover destination and a chosen kind; `traktOnArt` is the lighter tint that reads over a
    /// poster.
    public static let trakt = Color(hex: 0x6438D0)
    public static let traktDeep = Color(hex: 0x47249C)
    public static let traktOnArt = Color(hex: 0xB49CFF)
}
