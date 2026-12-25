import CrucibleCore
import Foundation

extension DownloadItem: ListSortable {
    func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .show: return .name(showTitle)
        case .episode: return .count(episodeNumber.map { (seasonNumber ?? 0) * 100_000 + $0 })
        case .year: return .count(year)
        case .dateAdded: return .date(completedAt ?? createdAt)
        case .size: return .number(Double(totalBytes))
        case .duration: return durationMs > 0 ? .count(durationMs) : nil
        case .progress: return viewOffsetMs > 0 && durationMs > 0 ? .number(min(1, Double(viewOffsetMs) / Double(durationMs))) : nil
        default: return nil
        }
    }
}

/// A row of Ready to Watch: a film, or a show's episodes together, which count as the newest, the whole size and the length of them all.
enum ReadyDownload: ListSortable {
    case movie(DownloadItem)
    case show(DownloadedShowGroup)

    func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch self {
        case .movie(let item):
            return field == .itemCount ? .count(1) : item.sortValue(field)
        case .show(let group):
            switch field {
            case .title: return .name(group.title)
            case .dateAdded: return .date(group.items.map { $0.completedAt ?? $0.createdAt }.max())
            case .size: return .number(Double(group.totalBytes))
            case .duration: return .count(group.items.reduce(0) { $0 + $1.durationMs })
            case .itemCount: return .count(group.items.count)
            default: return nil
            }
        }
    }
}
