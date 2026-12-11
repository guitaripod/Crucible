import Foundation
import Testing
@testable import CrucibleWeb

/// What yt-dlp and ffmpeg report of a download, as the progress views read it.
@Suite struct DownloadProgressTests {
    @Test func readsYtDlpsProgressLine() throws {
        let progress = try #require(DownloadProgress(ytDlpLine: "@crucible  42.3%| 12.34MiB/s|00:42"))
        #expect(progress.phase == .downloading)
        #expect(progress.fraction == 0.423)
        #expect(progress.speed == "12.34MiB/s")
        #expect(progress.eta == "00:42")
    }

    @Test func leavesOutWhatYtDlpDoesNotKnowYet() throws {
        let progress = try #require(DownloadProgress(ytDlpLine: "@crucible   0.2%| Unknown B/s|Unknown"))
        #expect(progress.fraction == 0.002)
        #expect(progress.speed == nil)
        #expect(progress.eta == nil)
    }

    @Test func takesTheColourCodesOutOfAPercentage() throws {
        let progress = try #require(DownloadProgress(ytDlpLine: "@crucible \u{1B}[0;94m 99.9%\u{1B}[0m|1.2MiB/s|00:00"))
        #expect(progress.phase == .finishing)
    }

    @Test func ignoresEveryOtherLine() {
        #expect(DownloadProgress(ytDlpLine: "12.3%") == nil)
        #expect(DownloadProgress(ytDlpLine: "download:@crucible 12%|1MiB/s|00:01") == nil)
    }

    @Test func readsFfmpegsProgressStream() throws {
        let start = try #require(DownloadProgress(ffmpegLine: "out_time_us=5000000", duration: 10))
        #expect(start.phase == .converting)
        #expect(start.fraction == 0.5)
        let end = try #require(DownloadProgress(ffmpegLine: "progress=end", duration: 10))
        #expect(end.fraction == 1)
        #expect(DownloadProgress(ffmpegLine: "frame=42", duration: 10) == nil)
    }

    @Test func readsOutTimeMsAsTheMicrosecondsFfmpegWritesThere() throws {
        let micro = try #require(DownloadProgress(ffmpegLine: "out_time_us=2500000", duration: 10))
        let misnamed = try #require(DownloadProgress(ffmpegLine: "out_time_ms=2500000", duration: 10))
        #expect(misnamed == micro)
        #expect(misnamed.fraction == 0.25)
        #expect(DownloadProgress(ffmpegLine: "out_time_ms=N/A", duration: 10) == nil)
    }
}
