import Foundation
import Testing
@testable import CrucibleCore

@Suite(.serialized)
@MainActor
struct EyeComfortTests {
    private static let keys = [
        "eyeComfort.level", "eyeComfort.press", "eyeComfort.followsSleepTimer", "eyeComfort.holdPlayPause",
        "eyeComfort.evening.warmth", "eyeComfort.evening.brightness", "eyeComfort.bedtime.warmth", "eyeComfort.bedtime.brightness",
    ]

    private func isolated(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let previous = Self.keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            EyeComfort.forget()
            for (key, value) in previous {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        EyeComfort.forget()
        try body()
    }

    @Test func startsOffWithBothLightsAsTheyCome() {
        isolated {
            #expect(EyeComfort.light == .none)
            for level in EyeComfort.Level.lit { #expect(EyeComfort.mix(of: level) == .standard(level)) }
        }
    }

    @Test func bedtimeLeavesFarLessLightThanEveningAndNextToNoBlue() {
        let evening = EyeComfort.Mix.standard(.evening).light
        let bedtime = EyeComfort.Mix.standard(.bedtime).light
        #expect(evening.red > 0.9 && evening.blue > 0.4)
        #expect(bedtime.strength < evening.strength / 3)
        #expect(bedtime.blue < 0.03)
        #expect(bedtime.linear.blue < bedtime.blue)
        #expect(EyeComfort.Light.none.linear == .none)
    }

    @Test func aPressGoesBackAndForthBetweenTheTwoLights() {
        isolated {
            var seen: [EyeComfort.Level] = []
            for _ in 0..<4 {
                EyeComfort.press()
                seen.append(Preferences.eyeComfort)
            }
            #expect(seen == [.evening, .bedtime, .evening, .bedtime])
        }
    }

    @Test func aPressCanPassThroughOff() {
        isolated {
            Preferences.eyeComfortPress = .throughOff
            EyeComfort.set(.bedtime)
            EyeComfort.press()
            #expect(Preferences.eyeComfort == .off)
            EyeComfort.press()
            #expect(Preferences.eyeComfort == .evening)
        }
    }

    @Test func stepsStopAtTheEnds() {
        isolated {
            EyeComfort.step(-1)
            #expect(Preferences.eyeComfort == .off)
            for _ in 0..<5 { EyeComfort.step(1) }
            #expect(Preferences.eyeComfort == .bedtime)
        }
    }

    @Test func eachLightKeepsItsOwnSlidersWithinTheirRange() {
        isolated {
            EyeComfort.set(.brightness, to: 0, of: .bedtime)
            EyeComfort.adjust(.warmth, of: .evening, by: 2)
            #expect(EyeComfort.mix(of: .bedtime) == EyeComfort.Mix(warmth: 100, brightness: 15))
            #expect(EyeComfort.mix(of: .evening).warmth == EyeComfort.Mix.standard(.evening).warmth + 10)
            EyeComfort.set(.warmth, toFraction: 0.52, of: .evening)
            #expect(EyeComfort.value(.warmth, of: .evening) == 50)
            EyeComfort.set(.brightness, toFraction: 1, of: .bedtime)
            #expect(EyeComfort.value(.brightness, of: .bedtime) == 100)
            EyeComfort.restoreMixes()
            #expect(EyeComfort.mix(of: .bedtime) == .standard(.bedtime))
        }
    }

    @Test func movingASliderShowsItsLightWhicheverIsOn() {
        isolated {
            EyeComfort.set(.warmth, to: 80, of: .bedtime)
            #expect(Preferences.eyeComfort == .off)
            #expect(EyeComfort.light == EyeComfort.mix(of: .bedtime).light)
            #expect(EyeComfort.lastChange == .adjusted)
            EyeComfort.set(.evening)
            #expect(EyeComfort.light == EyeComfort.mix(of: .evening).light)
            #expect(EyeComfort.lastChange == .switched)
        }
    }

    @Test func theSleepTimerBringsBedtimeOnlyWhenAsked() {
        isolated {
            EyeComfort.sleepTimerWasSet()
            #expect(Preferences.eyeComfort == .off)
            Preferences.eyeComfortFollowsSleepTimer = true
            EyeComfort.sleepTimerWasSet()
            #expect(Preferences.eyeComfort == .bedtime)
        }
    }

    @Test func theSettingsReadAndWriteTheSameSliders() throws {
        try isolated {
            let setting = PreferenceSetting.eyeComfortBedtimeBrightness
            #expect(setting.valueLabel == EyeComfortCopy.percent(40))
            #expect(!setting.isChanged)
            setting.select(try #require(setting.choices.first { $0.id == 20 }))
            #expect(EyeComfort.value(.brightness, of: .bedtime) == 20)
            #expect(setting.isChanged)
            PreferenceSetting.eyeComfort.select(try #require(PreferenceSetting.eyeComfort.choices.last))
            #expect(Preferences.eyeComfort == .bedtime)
        }
    }

    @Test func everyAppListsItAndThePlayersFirstButtonsIncludeIt() {
        #expect(PlayerDeckControl.standard.contains(.eyeComfort))
        #expect(SettingsCatalog.entries(on: .phone).contains { $0.item == .destination(.eyeComfort) })
        #expect(SettingsCatalog.entries(on: .tv).contains { $0.item == .destination(.eyeComfort) })
        #expect(SettingsCatalog.entries(on: .linux).contains { $0.item == .preference(.eyeComfortBedtimeWarmth) })
    }
}
