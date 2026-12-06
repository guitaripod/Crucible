import Testing
@testable import CrucibleCore

struct DrawerMotionTests {
    private let motion = DrawerMotion(travel: 360)

    @Test func followsTheFingerPointForPoint() {
        #expect(motion.place(from: 0, translation: 90) == 0.25)
        #expect(motion.place(from: 1, translation: -180) == 0.5)
        #expect(motion.place(from: 0.5, translation: -400) == 0)
        #expect(motion.offset(place: 0) == -360)
        #expect(motion.offset(place: 1) == 0)
        #expect(motion.place(offset: -90) == 0.75)
    }

    @Test func givesWayLessAndLessPastOpen() {
        let short = motion.place(from: 1, translation: 40)
        let long = motion.place(from: 1, translation: 400)
        let endless = motion.place(from: 1, translation: 100_000)
        #expect(short > 1 && short < 1 + 40.0 / 360)
        #expect(long > short && long - 1 < (short - 1) * 10)
        #expect(endless < 2)
        #expect(abs(DrawerMotion.rubberBand(10, room: 360) - 10 * DrawerMotion.give) < 0.2)
    }

    @Test func takenPastOpenItCarriesOnFromWhereItIs() {
        let stretched = motion.place(from: 1, translation: 120)
        #expect(abs(motion.place(from: stretched, translation: 0) - stretched) < 1e-9)
        #expect(motion.place(from: stretched, translation: 30) > stretched)
        #expect(abs(motion.place(from: stretched, translation: -120) - 1) < 1e-9)
        #expect(abs(motion.place(offset: motion.offset(place: stretched)) - stretched) < 1e-9)
    }

    @Test func aFlickDecidesWhateverTheDistance() {
        #expect(motion.opens(place: 0.05, velocity: 600))
        #expect(!motion.opens(place: 0.95, velocity: -600))
    }

    @Test func aSlowReleaseGoesToTheNearerEndItWasHeadingFor() {
        #expect(!motion.opens(place: 0.3, velocity: 0))
        #expect(motion.opens(place: 0.7, velocity: 0))
        #expect(motion.opens(place: 0.4, velocity: 300))
        #expect(!motion.opens(place: 0.6, velocity: -300))
        #expect(motion.opens(place: 0.5, velocity: 0))
    }

    @Test func theSpringLeavesAtTheFingersSpeed() {
        #expect(motion.springStart(from: 0.5, to: 1, velocity: 900) == 5)
        #expect(motion.springStart(from: 0.5, to: 0, velocity: -900) == 5)
        #expect(motion.springStart(from: 0.5, to: 1, velocity: -360) == -2)
        #expect(motion.springStart(from: 0.99, to: 1, velocity: 4000) == DrawerMotion.fastestStart)
        #expect(motion.springStart(from: 1, to: 1, velocity: 900) == 0)
    }

    @Test func arrivesSoonAfterAFlickAndWithinAFifthOfASecond() {
        #expect(abs(motion.arrival(from: 0.5, to: 1, velocity: 1800) - 0.1) < 1e-9)
        #expect(motion.arrival(from: 0, to: 1, velocity: 0) == 0.2)
        #expect(motion.arrival(from: 0.5, to: 1, velocity: -900) == 0.2)
        #expect(motion.arrival(from: 1, to: 1, velocity: 900) == 0.02)
    }
}
