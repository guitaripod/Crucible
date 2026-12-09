import Kiln

/// The colours that mark a destination as the service it is: a library is Plex's gold, the web is YouTube's red, Live TV
/// is red and a download is green, so a sidebar row is told apart by its mark before its name is read. A destination
/// that stands for the app itself, Home or Search or You, keeps the label colour.
public enum Brand {
    public static let plex = Color(hex: 0xE5A00D)
    public static let youtube = Color(hex: 0xFF0000)
    public static let live = Color(hex: 0xE50914)
    public static let downloads = Color(hex: 0x30D158)
}
