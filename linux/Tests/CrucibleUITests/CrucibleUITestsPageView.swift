import Foundation
import Testing
@testable import CrucibleUI
@testable import Kiln

/// How many measurements a page's sections have answered.
@MainActor
private final class MeasurementCounter {
    var count = 0
}

/// A page section that counts every measurement it answers and reports a fixed height, so a test can see which sections
/// a layout pass touched.
@MainActor
private final class CountingSection: View {
    private let counter: MeasurementCounter
    private let fixedHeight: Float
    private(set) var measurements = 0

    init(height: Float, counter: MeasurementCounter) {
        self.fixedHeight = height
        self.counter = counter
        super.init()
    }

    override func sizeThatFits(_ size: Size) -> Size {
        measurements += 1
        counter.count += 1
        return Size(width: size.width, height: fixedHeight)
    }
}

/// A page's layout passes: every section measured on a normal pass, and only the sections near the viewport while a live
/// resize reuses the heights of the rest.
@MainActor
@Suite(.serialized) struct PageViewMeasureTests {
    private var rowHeight: Float { 40 }
    private var rowCount: Int { 300 }
    private var pageWidth: Float { 400 }
    private var pageHeight: Float { 800 }
    private var pageTopInset: Float { 20 }
    private var pageBottomInset: Float { 30 }

    private var fullHeight: Float { Float(rowCount) * rowHeight }
    private var contentHeight: Float { pageTopInset + fullHeight + pageBottomInset }

    /// A 400 x 800 page of 300 rows, each of which counts being asked for its height.
    private func makePage(_ counter: MeasurementCounter) -> (page: PageView, sections: [CountingSection]) {
        let page = PageView()
        page.frame = Rect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        page.topInset = pageTopInset
        page.bottomInset = pageBottomInset
        let sections = (0..<rowCount).map { _ in CountingSection(height: rowHeight, counter: counter) }
        page.setSections(sections as [View])
        return (page, sections)
    }

    /// Checks the sections sit one under the next from the page's top inset, all as wide as the page, and the page is as
    /// long as they make it.
    private func expectStacked(_ sections: [CountingSection], in page: PageView) {
        var y = page.topInset
        for section in sections {
            #expect(section.frame.minY == y)
            #expect(section.frame.height == rowHeight)
            #expect(section.frame.width == page.frame.width)
            y += section.frame.height
        }
        #expect(page.contentLength == y + page.bottomInset)
    }

    @Test func aNormalLayoutMeasuresEverySectionAndStacksThemWithoutGaps() {
        let counter = MeasurementCounter()
        let (page, sections) = makePage(counter)
        page.layoutIfNeeded()
        #expect(counter.count == rowCount)
        expectStacked(sections, in: page)
        #expect(page.contentLength == contentHeight)
    }

    @Test func turningTheModeOnMarksLayoutAtTheSameWidth() {
        let counter = MeasurementCounter()
        let (page, _) = makePage(counter)
        page.layoutIfNeeded()
        page.measuresVisibleSectionsOnly = true
        page.layoutIfNeeded()
        #expect(counter.count > rowCount, "the mode's own change lays the page out again, measuring the rows near the viewport")
    }

    @Test func aLiveResizeMeasuresOnlyTheSectionsNearTheViewport() {
        let counter = MeasurementCounter()
        let (page, sections) = makePage(counter)
        page.layoutIfNeeded()
        page.measuresVisibleSectionsOnly = true
        counter.count = 0
        page.frame = Rect(x: 0, y: 0, width: 420, height: pageHeight)
        page.layoutIfNeeded()
        #expect(counter.count > 0)
        #expect(counter.count < 80, "the band around the viewport covers about 30 of the page's 300 rows")
        #expect(sections[0].measurements == 2, "the rows on screen are measured at the new width")
        #expect(sections[rowCount - 1].measurements == 1, "the rows far below the viewport keep the height they had")
        expectStacked(sections, in: page)
        #expect(page.contentLength == contentHeight)
    }

    @Test func turningTheModeOffMeasuresEverySectionAgain() {
        let counter = MeasurementCounter()
        let (page, _) = makePage(counter)
        page.layoutIfNeeded()
        page.measuresVisibleSectionsOnly = true
        page.frame = Rect(x: 0, y: 0, width: 420, height: pageHeight)
        page.layoutIfNeeded()
        page.measuresVisibleSectionsOnly = false
        counter.count = 0
        page.frame = Rect(x: 0, y: 0, width: 440, height: pageHeight)
        page.layoutIfNeeded()
        #expect(counter.count == rowCount, "leaving a live resize corrects every height at the new width")
        #expect(page.contentLength == contentHeight)
    }

    @Test func theMeasuredBandFollowsTheOffset() {
        let counter = MeasurementCounter()
        let (page, sections) = makePage(counter)
        page.layoutIfNeeded()
        page.measuresVisibleSectionsOnly = true
        page.setOffset(page.maximumOffset, animated: false)
        page.frame = Rect(x: 0, y: 0, width: 420, height: pageHeight)
        page.layoutIfNeeded()
        #expect(sections.prefix(200).allSatisfy { $0.measurements == 1 }, "a resize at the end of the page leaves the top rows alone")
        #expect(sections.suffix(30).allSatisfy { $0.measurements == 2 }, "the rows around the viewport are measured at the new width")
    }

    @Test func aSectionTakenOffThePageIsMeasuredAnewWhenItReturns() {
        let counter = MeasurementCounter()
        let (page, sections) = makePage(counter)
        page.layoutIfNeeded()
        page.measuresVisibleSectionsOnly = true
        page.setSections(Array(sections.dropLast(50)) as [View])
        page.setSections(sections as [View])
        page.layoutIfNeeded()
        #expect(sections.suffix(50).allSatisfy { $0.measurements == 2 }, "the heights of sections the page dropped are forgotten, so the returning rows are measured")
        #expect(sections[200].measurements == 1, "the rows that stayed on the page reuse the heights they had")
    }
}
