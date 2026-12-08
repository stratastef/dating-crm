import CoreGraphics
import Testing
@testable import DatingCRM

struct FaceFramingTests {
    /// A tight headshot, like the demo photos: the face in the middle.
    let headshot = CGSize(width: 256, height: 256)
    let headshotFace = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.5)

    @Test func aHeadshotOnATallReviewCardPutsTheFaceInTheMiddleOfTheOpenPartAboveThePlate() {
        let rect = FaceFraming.rect(
            imageSize: headshot, face: headshotFace, frame: CGSize(width: 374, height: 620), window: 250)

        #expect(rect.width == 374)  // covers the width, not the whole card, so the face fits above the plate
        #expect(abs(rect.minY + headshotFace.midY * rect.height - 125) < 0.01)
        #expect(rect.minY + headshotFace.maxY * rect.height <= 250)
        #expect(rect.minY <= 0 && rect.maxY >= 250)  // the open part is all photo
    }

    @Test func aPortraitWithTheFaceHighStillCoversTheWholeFrame() {
        let portrait = CGSize(width: 600, height: 800)
        let face = CGRect(x: 0.35, y: 0.12, width: 0.3, height: 0.22)

        let rect = FaceFraming.rect(imageSize: portrait, face: face, frame: CGSize(width: 374, height: 400), window: 310)

        #expect(rect.minX <= 0 && rect.maxX >= 374)
        #expect(rect.minY <= 0 && rect.maxY >= 400)
        #expect(rect.minY + face.maxY * rect.height <= 310)
    }

    @Test func theFaceIsCenteredInTheOpenPartNotInTheWholeFrame() {
        let portrait = CGSize(width: 600, height: 800)
        let face = CGRect(x: 0.35, y: 0.2, width: 0.3, height: 0.22)
        let frame = CGSize(width: 374, height: 400)

        let rect = FaceFraming.rect(imageSize: portrait, face: face, frame: frame, window: 300)

        #expect(abs(rect.minY + face.midY * rect.height - 150) < 0.01)
        #expect(rect.minY <= 0 && rect.maxY >= frame.height)
    }

    @Test func aFaceOffToTheSideIsCenteredAcrossAsFarAsTheWidthAllows() {
        let wide = CGSize(width: 1200, height: 800)
        let face = CGRect(x: 0.1, y: 0.2, width: 0.1, height: 0.15)

        let rect = FaceFraming.rect(imageSize: wide, face: face, frame: CGSize(width: 374, height: 400), window: 300)

        #expect(rect.minX == 0)  // the face is near the left edge: the photo goes no further right than its edge
        #expect(rect.maxX >= 374)
    }

    @Test func withNoFaceThePhotoFillsTheFrameCentered() {
        let rect = FaceFraming.rect(imageSize: headshot, face: nil, frame: CGSize(width: 374, height: 620), window: 250)

        #expect(rect == CGRect(x: -123, y: 0, width: 620, height: 620))
    }

    @Test func withNoPlateTheFaceCenteredPhotoCoversTheFrame() {
        let rect = FaceFraming.rect(
            imageSize: headshot, face: headshotFace, frame: CGSize(width: 402, height: 340), window: .infinity)

        #expect(rect.width == 402 && rect.height == 402)
        #expect(abs(rect.minY + headshotFace.midY * rect.height - 170) < 0.01)
    }
}
