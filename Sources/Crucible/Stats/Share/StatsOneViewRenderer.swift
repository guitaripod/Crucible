import CrucibleStats
import CrucibleStatsUI
@preconcurrency import UIKit

/// Bakes the One View the viewer assembled into a shareable card. One layout packs every selected
/// block into a grid that fits the format, so any combination of modules and any of the three shapes
/// still reads as one card.
struct StatsOneViewRenderer {
    func render(_ content: StatsOneView, format: StatsOneViewFormat, posters: [String: UIImage]) -> UIImage {
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: format.size, format: rendererFormat)
        return renderer.image { context in
            OneViewComposition(canvas: WrappedShareCanvas(context: context.cgContext, size: format.size), content: content, posters: posters).draw()
        }
    }
}

private struct OneViewComposition {
    let canvas: WrappedShareCanvas
    let content: StatsOneView
    let posters: [String: UIImage]

    private var scale: CGFloat { min(canvas.size.width / 1080, canvas.size.height / 1350) }
    private var margin: CGFloat { 64 * scale }
    private var gap: CGFloat { 24 * scale }
    private var contentWidth: CGFloat { canvas.size.width - margin * 2 }

    private struct Row {
        let cells: [StatsOneView.Cell]
        let weight: CGFloat
        let isFullWidth: Bool
    }

    func draw() {
        canvas.fillBackground()
        canvas.drawGlow(center: CGPoint(x: canvas.size.width * 0.9, y: canvas.size.height * 0.1), radius: canvas.size.width * 0.7, alpha: 0.3)
        canvas.drawGlow(center: CGPoint(x: 0, y: canvas.size.height), radius: canvas.size.width * 0.6, alpha: 0.14)
        let headerHeight = drawHeader()
        let heroHeight = drawHero(top: margin + headerHeight + 22 * scale)
        drawRows(top: margin + headerHeight + 22 * scale + heroHeight + gap)
        drawFooter()
    }

    private func drawHeader() -> CGFloat {
        canvas.drawWordmark(at: CGPoint(x: margin, y: margin * 0.8), markSize: 46 * scale, textSize: 30 * scale)
        canvas.drawPeriodPill(content.period, trailingX: canvas.size.width - margin, top: margin * 0.8 + 4 * scale, height: 46 * scale, fontSize: 22 * scale)
        return 60 * scale
    }

    private func drawHero(top: CGFloat) -> CGFloat {
        if content.hasHero {
            let eyebrowFont = WrappedShareCanvas.rounded(26 * scale, .heavy)
            canvas.drawText(content.heroEyebrow.uppercased(), font: eyebrowFont, color: WrappedInk.accent, in: CGRect(x: margin, y: top, width: contentWidth, height: eyebrowFont.lineHeight), kern: 3.5 * scale)
            let baseline = canvas.drawHeroFigure(content.heroValue, unit: content.heroUnit, origin: CGPoint(x: margin - 4 * scale, y: top + 34 * scale), maxWidth: contentWidth, fontSize: 150 * scale)
            let detailFont = WrappedShareCanvas.rounded(26 * scale, .semibold)
            canvas.drawText(content.heroDetail, font: detailFont, color: WrappedInk.secondary, in: CGRect(x: margin, y: baseline + 16 * scale, width: contentWidth, height: detailFont.lineHeight))
            return baseline + 16 * scale + detailFont.lineHeight - top
        }
        let headlineFont = WrappedShareCanvas.rounded(52 * scale, .heavy)
        let height = canvas.drawText(content.headline, font: headlineFont, color: WrappedInk.label, in: CGRect(x: margin, y: top, width: contentWidth, height: headlineFont.lineHeight * 2), lines: 2)
        let detailFont = WrappedShareCanvas.rounded(26 * scale, .semibold)
        canvas.drawText(content.heroDetail, font: detailFont, color: WrappedInk.secondary, in: CGRect(x: margin, y: top + height + 10 * scale, width: contentWidth, height: detailFont.lineHeight))
        return height + 10 * scale + detailFont.lineHeight
    }

    private func drawRows(top: CGFloat) {
        let rows = pack()
        guard !rows.isEmpty else { return }
        let footerReserve = 72 * scale
        let available = max(120 * scale, canvas.size.height - top - footerReserve - margin * 0.6)
        let totalGap = gap * CGFloat(rows.count - 1)
        let weightSum = rows.reduce(0) { $0 + $1.weight }
        let body = max(0, available - totalGap)
        var y = top
        for row in rows {
            let height = body * row.weight / max(0.001, weightSum)
            let rect = CGRect(x: margin, y: y, width: contentWidth, height: height)
            if row.isFullWidth {
                drawCell(row.cells[0], in: rect)
            } else {
                let cellGap = gap
                let width = (contentWidth - cellGap) / 2
                for (index, cell) in row.cells.enumerated() {
                    let cellRect = CGRect(x: margin + CGFloat(index) * (width + cellGap), y: y, width: width, height: height)
                    drawCell(cell, in: cellRect)
                }
            }
            y += height + gap
        }
    }

    private func drawFooter() {
        let font = WrappedShareCanvas.rounded(20 * scale, .semibold)
        canvas.drawText(String(localized: "MADE WITH CRUCIBLE"), font: font, color: WrappedInk.tertiary, in: CGRect(x: margin, y: canvas.size.height - margin * 0.75, width: contentWidth, height: font.lineHeight), alignment: .center, kern: 2.5 * scale)
    }

    // MARK: - Packing

    private func pack() -> [Row] {
        let byModule = Dictionary(uniqueKeysWithValues: content.cells.map { ($0.module, $0) })
        var rows = [Row]()
        func append(_ modules: [StatsOneViewModule]) {
            let cells = modules.compactMap { byModule[$0] }
            guard !cells.isEmpty else { return }
            let weight = cells.map { weight(of: $0) }.max() ?? 1
            rows.append(Row(cells: cells, weight: weight, isFullWidth: cells.count == 1))
        }
        append([.vitals, .taste])
        if let titles = byModule[.titles] {
            rows.append(Row(cells: [titles], weight: weight(of: titles), isFullWidth: true))
        }
        append([.rhythm, .libraries])
        return rows
    }

    private func weight(of cell: StatsOneView.Cell) -> CGFloat {
        switch cell.module {
        case .titles: return 2.2
        case .rhythm: return 1.25
        case .libraries: return 1.05
        case .vitals, .taste, .hours: return 1.55
        }
    }

    // MARK: - Cells

    private func drawCell(_ cell: StatsOneView.Cell, in rect: CGRect) {
        let well = UIBezierPath(roundedRect: rect, cornerRadius: 22 * scale)
        WrappedInk.well.setFill()
        well.fill()
        WrappedInk.hairline.setStroke()
        well.lineWidth = 2 * scale
        well.stroke()

        let inset = 20 * scale
        let inner = rect.insetBy(dx: inset, dy: inset * 0.8)
        let titleHeight = drawSectionTitle(cell.title, in: CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: 26 * scale))
        let body = CGRect(x: inner.minX, y: inner.minY + titleHeight + 12 * scale, width: inner.width, height: inner.height - titleHeight - 12 * scale)
        switch cell.module {
        case .vitals: drawVitals(cell, in: body)
        case .titles: drawTitles(cell, in: body)
        case .taste: drawTaste(cell, in: body)
        case .rhythm: drawRhythm(cell, in: body)
        case .libraries: drawLibraries(cell, in: body)
        case .hours: break
        }
    }

    @discardableResult
    private func drawSectionTitle(_ text: String, in rect: CGRect) -> CGFloat {
        let font = WrappedShareCanvas.rounded(21 * scale, .heavy)
        let width = canvas.textWidth(text.uppercased(), font: font, kern: 2.5 * scale)
        canvas.drawText(text.uppercased(), font: font, color: WrappedInk.accent, in: CGRect(x: rect.minX, y: rect.minY, width: min(rect.width, width + 8 * scale), height: font.lineHeight), kern: 2.5 * scale)
        let lineY = rect.minY + font.lineHeight / 2
        if width + 20 * scale < rect.width {
            canvas.drawHairline(from: CGPoint(x: rect.minX + width + 14 * scale, y: lineY), to: CGPoint(x: rect.maxX, y: lineY))
        }
        return font.lineHeight
    }

    private func drawVitals(_ cell: StatsOneView.Cell, in rect: CGRect) {
        let figures = cell.figures.prefix(4)
        guard !figures.isEmpty else { return }
        let wide = rect.width > 560 * scale
        let columns = figures.count == 4 && wide ? 4 : 2
        let rows = Int(ceil(Double(figures.count) / Double(columns)))
        let cellWidth = rect.width / CGFloat(columns)
        let cellHeight = rect.height / CGFloat(max(1, rows))
        let valueFont = WrappedShareCanvas.rounded(min(52 * scale, cellHeight * 0.56), .heavy)
        let labelFont = WrappedShareCanvas.fitted(WrappedShareCanvas.rounded(min(18 * scale, cellHeight * 0.2), .bold), to: figures.map { $0.label.uppercased() }, kern: 1.2 * scale, width: cellWidth - 10 * scale)
        let contentHeight = valueFont.lineHeight + labelFont.lineHeight
        for (index, figure) in figures.enumerated() {
            let column = index % columns
            let row = index / columns
            let x = rect.minX + CGFloat(column) * cellWidth
            let cellTop = rect.minY + CGFloat(row) * cellHeight
            let y = cellTop + max(0, (cellHeight - contentHeight) / 2)
            canvas.drawText(figure.value, font: valueFont, color: WrappedInk.label, in: CGRect(x: x, y: y, width: cellWidth, height: valueFont.lineHeight), kern: -1)
            canvas.drawText(figure.label.uppercased(), font: labelFont, color: WrappedInk.tertiary, in: CGRect(x: x, y: y + valueFont.lineHeight - 2 * scale, width: cellWidth, height: labelFont.lineHeight), kern: 1.2 * scale)
        }
    }

    private func drawTitles(_ cell: StatsOneView.Cell, in rect: CGRect) {
        let titles = Array(cell.titles.prefix(3))
        guard let lead = titles.first else { return }
        let leadWidth = max(60 * scale, min(rect.width * 0.42, rect.height / 1.5))
        let leadRect = CGRect(x: rect.minX, y: rect.minY, width: leadWidth, height: rect.height)
        drawPoster(lead, in: leadRect, highlighted: true)

        let textX = leadRect.maxX + 18 * scale
        let textWidth = max(40, rect.maxX - textX)
        let nameFont = WrappedShareCanvas.fitted(WrappedShareCanvas.rounded(24 * scale, .bold), to: [lead.name], kern: 0, width: textWidth)
        let captionFont = WrappedShareCanvas.rounded(17 * scale, .medium)
        let nameHeight = canvas.drawText(lead.name, font: nameFont, color: WrappedInk.label, in: CGRect(x: textX, y: rect.minY + 2 * scale, width: textWidth, height: nameFont.lineHeight * 2), lines: 2)
        canvas.drawText(lead.caption, font: captionFont, color: WrappedInk.tertiary, in: CGRect(x: textX, y: rect.minY + 2 * scale + nameHeight + 2 * scale, width: textWidth, height: captionFont.lineHeight))

        let runners = titles.dropFirst()
        guard !runners.isEmpty else { return }
        let rankFont = WrappedShareCanvas.rounded(22 * scale, .heavy)
        let rowTitleFont = WrappedShareCanvas.fitted(WrappedShareCanvas.rounded(20 * scale, .semibold), to: runners.map(\.name), kern: 0, width: textWidth - 30 * scale)
        let rowSpacing = rowTitleFont.lineHeight + captionFont.lineHeight + 8 * scale
        let blockHeight = rowSpacing * CGFloat(runners.count)
        let blockTop = rect.minY + 2 * scale + nameHeight + captionFont.lineHeight + 14 * scale
        var y = blockTop + max(0, (rect.maxY - blockTop - blockHeight) * 0.35)
        for (index, title) in runners.enumerated() {
            canvas.drawText("\(index + 2)", font: rankFont, color: WrappedInk.accent, in: CGRect(x: textX, y: y, width: 26 * scale, height: rankFont.lineHeight))
            canvas.drawText(title.name, font: rowTitleFont, color: WrappedInk.secondary, in: CGRect(x: textX + 30 * scale, y: y + 2 * scale, width: textWidth - 30 * scale, height: rowTitleFont.lineHeight))
            canvas.drawText(title.caption, font: captionFont, color: WrappedInk.tertiary, in: CGRect(x: textX + 30 * scale, y: y + 2 * scale + rowTitleFont.lineHeight, width: textWidth - 30 * scale, height: captionFont.lineHeight))
            y += rowSpacing
        }
    }

    private func drawPoster(_ title: StatsOneView.Title, in rect: CGRect, highlighted: Bool) {
        let radius = 12 * scale
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
        WrappedInk.well.setFill()
        path.fill()
        if let thumb = title.thumb, let image = posters[thumb] {
            canvas.context.saveGState()
            path.addClip()
            canvas.drawAspectFill(image, in: rect)
            canvas.context.restoreGState()
        } else {
            canvas.drawSymbol(title.symbol, in: rect, pointSize: rect.width * 0.3)
        }
        path.lineWidth = highlighted ? 4 * scale : 2 * scale
        (highlighted ? WrappedInk.accent : WrappedInk.hairline).setStroke()
        path.stroke()
    }

    private func drawTaste(_ cell: StatsOneView.Cell, in rect: CGRect) {
        let figures = Array(cell.figures.prefix(3))
        guard !figures.isEmpty else { return }
        let rowHeight = rect.height / CGFloat(figures.count)
        let rowFont = WrappedShareCanvas.fitted(WrappedShareCanvas.rounded(min(20 * scale, rowHeight * 0.34), .semibold), to: figures.map(\.label), kern: 0, width: rect.width - 70 * scale)
        let valueFont = WrappedShareCanvas.rounded(min(20 * scale, rowHeight * 0.34), .heavy)
        let barHeight = max(4 * scale, rowHeight * 0.12)
        for (index, figure) in figures.enumerated() {
            let fraction = index < cell.fractions.count ? CGFloat(cell.fractions[index]) : 0
            let y = rect.minY + CGFloat(index) * rowHeight
            canvas.drawText(figure.label, font: rowFont, color: WrappedInk.secondary, in: CGRect(x: rect.minX, y: y, width: rect.width - 70 * scale, height: rowFont.lineHeight))
            canvas.drawText(figure.value, font: valueFont, color: WrappedInk.label, in: CGRect(x: rect.maxX - 64 * scale, y: y, width: 64 * scale, height: valueFont.lineHeight), alignment: .right)
            let bar = CGRect(x: rect.minX, y: y + rowFont.lineHeight + 4 * scale, width: rect.width, height: barHeight)
            WrappedInk.hairline.setFill()
            UIBezierPath(roundedRect: bar, cornerRadius: barHeight / 2).fill()
            let fillRect = CGRect(x: bar.minX, y: bar.minY, width: max(3 * scale, bar.width * fraction), height: bar.height)
            StatsStyle.categoricalColor(index).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).setFill()
            UIBezierPath(roundedRect: fillRect, cornerRadius: barHeight / 2).fill()
        }
    }

    private func drawRhythm(_ cell: StatsOneView.Cell, in rect: CGRect) {
        guard let heatmap = cell.heatmap else { return }
        let noteFont = WrappedShareCanvas.rounded(20 * scale, .semibold)
        let noteHeight = cell.note == nil ? 0 : noteFont.lineHeight + 8 * scale
        let mapRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(40 * scale, rect.height - noteHeight))
        canvas.drawHeatmap(heatmap, in: mapRect)
        if let note = cell.note {
            canvas.drawText(note, font: noteFont, color: WrappedInk.tertiary, in: CGRect(x: rect.minX, y: rect.maxY - noteFont.lineHeight, width: rect.width, height: noteFont.lineHeight))
        }
    }

    private func drawLibraries(_ cell: StatsOneView.Cell, in rect: CGRect) {
        let figures = Array(cell.figures.prefix(3))
        guard !figures.isEmpty else { return }
        let barHeight = max(7 * scale, min(10 * scale, rect.height * 0.09))
        let barRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: barHeight)
        var x = barRect.minX
        let total = max(0.0001, cell.fractions.prefix(figures.count).reduce(0, +))
        for (index, fraction) in cell.fractions.prefix(figures.count).enumerated() {
            let width = max(3 * scale, barRect.width * CGFloat(fraction / total) - 3 * scale)
            StatsStyle.categoricalColor(index).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).setFill()
            UIBezierPath(roundedRect: CGRect(x: x, y: barRect.minY, width: width, height: barHeight), cornerRadius: barHeight / 2).fill()
            x += width + 3 * scale
        }
        let legendTop = barRect.maxY + 8 * scale
        let rowHeight = max(1, (rect.maxY - legendTop) / CGFloat(figures.count))
        let font = WrappedShareCanvas.fitted(WrappedShareCanvas.rounded(min(20 * scale, rowHeight * 0.4), .semibold), to: figures.map(\.label), kern: 0, width: rect.width - 80 * scale)
        let valueFont = WrappedShareCanvas.rounded(min(20 * scale, rowHeight * 0.4), .heavy)
        for (index, figure) in figures.enumerated() {
            let y = legendTop + CGFloat(index) * rowHeight
            canvas.drawText(figure.label, font: font, color: WrappedInk.secondary, in: CGRect(x: rect.minX, y: y, width: rect.width - 70 * scale, height: font.lineHeight))
            canvas.drawText(figure.value, font: valueFont, color: WrappedInk.label, in: CGRect(x: rect.maxX - 64 * scale, y: y, width: 64 * scale, height: valueFont.lineHeight), alignment: .right)
        }
    }
}
