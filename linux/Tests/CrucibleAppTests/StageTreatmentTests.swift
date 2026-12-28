import CrucibleCore
@testable import CrucibleApp
import Foundation
@testable import Kiln
import Testing

struct StageTreatmentTests {
    private func image(_ width: Int, _ height: Int, _ pixel: (Int, Int) -> [UInt8]) -> DecodedImage {
        var pixels: [UInt8] = []
        for row in 0..<height { for column in 0..<width { pixels += pixel(column, row) } }
        return DecodedImage(width: width, height: height, pixels: pixels)
    }

    private func request(_ width: Int, _ height: Int) throws -> ImageRequest {
        ImageRequest(url: try #require(URL(string: "http://127.0.0.1/a")), pixelWidth: width, pixelHeight: height)
    }

    private func alpha(_ image: DecodedImage, _ column: Int, _ row: Int) -> UInt8 { image.pixels[(row * image.width + column) * 4 + 3] }

    @Test func aPictureDissolvesAtItsLeadingAndBottomEdgesOnly() throws {
        let source = image(160, 90) { _, _ in [200, 100, 50, 255] }
        let drawn = try #require(StageTreatment.picture.apply(source, request(160, 90))).image
        #expect(alpha(drawn, 0, 10) == 0)
        #expect(alpha(drawn, 159, 0) == 255)
        #expect(alpha(drawn, 159, 89) < 4)
        #expect(alpha(drawn, 40, 10) < alpha(drawn, 70, 10))
    }

    @Test func aPictureIsDarkerUnderTheWords() throws {
        let source = image(160, 90) { _, _ in [200, 200, 200, 255] }
        let drawn = try #require(StageTreatment.picture.apply(source, request(160, 90))).image
        let row = 40 * 160
        #expect(drawn.pixels[(row + 40) * 4] < 160)
        #expect(drawn.pixels[(row + 159) * 4] == 200)
    }

    @Test func aPictureIsCutToItsRoom() throws {
        let source = image(160, 90) { _, _ in [200, 100, 50, 255] }
        let wide = try #require(StageTreatment.picture.apply(source, request(320, 90))).image
        #expect(wide.width == 160 && wide.height == 45)
        let narrow = try #require(StageTreatment.picture.apply(source, request(90, 90))).image
        #expect(narrow.width == 90 && narrow.height == 90)
    }

    @Test func aPictureTellsItsCorners() throws {
        let source = image(160, 90) { column, row in [column < 80 ? 255 : 0, row < 45 ? 255 : 0, 0, 255] }
        let light = try #require(StageTreatment.light(from: StageTreatment.picture.apply(source, request(160, 90))?.reading ?? []))
        #expect(light.topLeft == TitleLight.Shade(red: 1, green: 1, blue: 0))
        #expect(light.topRight == TitleLight.Shade(red: 0, green: 1, blue: 0))
        #expect(light.bottomLeft == TitleLight.Shade(red: 1, green: 0, blue: 0))
        #expect(light.bottomRight == TitleLight.Shade(red: 0, green: 0, blue: 0))
        #expect(StageTreatment.light(from: []) == nil)
    }

    @Test func aBlackLogoIsCutToItsInkAndDrawnWhite() throws {
        let source = image(40, 20) { column, row in (10..<30).contains(column) && (5..<15).contains(row) ? [12, 12, 12, 255] : [0, 0, 0, 0] }
        let logo = try #require(StageTreatment.logo.apply(source, request(40, 20))).image
        #expect(logo.width == 20 && logo.height == 10)
        #expect(Array(logo.pixels.prefix(4)) == [255, 255, 255, 255])
        #expect(StageTreatment.logo.apply(image(4, 4) { _, _ in [0, 0, 0, 0] }, try request(4, 4)) == nil)
    }
}
