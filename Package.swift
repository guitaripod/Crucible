// swift-tools-version: 6.0

import Foundation
import PackageDescription

let iosStamp: [LinkerSetting] = [
    .unsafeFlags(
        ["-Xlinker", "-platform_version", "-Xlinker", "ios", "-Xlinker", "17.4", "-Xlinker", "26.2"],
        .when(platforms: [.iOS])
    )
]

let widgetKeep: [LinkerSetting] = [
    .unsafeFlags(["-Xlinker", "-u", "-Xlinker", "_main"], .when(platforms: [.iOS]))
]

let grdb: Target.Dependency = .product(name: "GRDB", package: "GRDB.swift")
let midgarCore: Target.Dependency = .product(name: "MidgarCore", package: "MidgarKit")
let midgarCommerce: Target.Dependency = .product(name: "MidgarCommerce", package: "MidgarKit")
let midgarCommerceUI: Target.Dependency = .product(name: "MidgarCommerceUI", package: "MidgarKit")
let midgarUI: Target.Dependency = .product(name: "MidgarUI", package: "MidgarKit")
let midgarStage: Target.Dependency = .product(name: "MidgarStage", package: "MidgarKit")
let midgarBoardUI: Target.Dependency = .product(name: "MidgarBoardUI", package: "MidgarKit")
let midgarPortal: Target.Dependency = .product(name: "MidgarPortal", package: "MidgarKit")
let linuxCrypto: Target.Dependency = .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))

let coreOnly = ProcessInfo.processInfo.environment["CRUCIBLE_CORE_ONLY"] != nil
let benchOnly = ProcessInfo.processInfo.environment["CRUCIBLE_BENCH"] != nil
/// Core and the Apple Intelligence target with its tests alone, which run on a Mac against its own models:
/// `CRUCIBLE_INTELLIGENCE_ONLY=1 swift test --scratch-path .build-intel`.
let intelligenceOnly = ProcessInfo.processInfo.environment["CRUCIBLE_INTELLIGENCE_ONLY"] != nil
let intelligence: Target = .target(name: "CrucibleIntelligence", dependencies: ["CrucibleCore", midgarCore], resources: [.copy("Prompts")])

var products: [Product] = []

var dependencies: [Package.Dependency] = [
    .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    .package(url: "https://github.com/guitaripod/MidgarKit.git", exact: "4.39.0"),
    .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"6.0.0"),
]

var targets: [Target] = [
    .target(name: "CrucibleShelf"),
    .target(name: "CrucibleCore", dependencies: ["CrucibleShelf", midgarCore, linuxCrypto], resources: [.copy("Resources/guides.envelope.json")]),
    .target(name: "CrucibleStats", dependencies: ["CrucibleCore", grdb, midgarCore]),
]

#if os(macOS)
targets += [
    .target(name: "CrucibleDemo", dependencies: ["CrucibleCore"], resources: [.copy("Data")]),
    .testTarget(name: "CrucibleDemoTests", dependencies: ["CrucibleDemo", "CrucibleCore"]),
]
products += [.library(name: "CrucibleDemo", targets: ["CrucibleDemo"])]
#endif

/// The stand-in that answers as a Plex server from a Jellyfin one, for the UI tests (marketing/mock/jellyfin/README.md).
if ProcessInfo.processInfo.environment["CRUCIBLE_JELLYFIN_TRIAL"] != nil {
    #if os(Linux)
    targets += [
        .target(name: "CrucibleDemo", dependencies: ["CrucibleCore", midgarCore], resources: [.copy("Data")]),
    ]
    #endif
    targets.append(.executableTarget(name: "JellyfinRelay", dependencies: ["CrucibleCore", "CrucibleDemo"], path: "marketing/mock/jellyfin/relay"))
}

if benchOnly {
    targets.append(.executableTarget(name: "CrucibleBench", dependencies: ["CrucibleCore"]))
}

/// The Linux client (docs/LINUX.md): Kiln, the design system on it, the gallery and the app, in this package so they
/// reach Core's package-level API. Their sources live under `linux/`. Building them needs the vendored libmpv and
/// libplacebo (`linux/scripts/build-mpv.sh`) and AccessKit (`linux/scripts/build-accesskit.sh`), then
/// `PKG_CONFIG_PATH=linux/.build/mpv/lib/pkgconfig`.
func linuxClient() -> (products: [Product], targets: [Target]) {
    let products: [Product] = [
        .library(name: "CrucibleCore", targets: ["CrucibleCore"]),
        .library(name: "CrucibleStats", targets: ["CrucibleStats"]),
        .library(name: "Kiln", targets: ["Kiln"]),
        .library(name: "CrucibleUI", targets: ["CrucibleUI"]),
        .executable(name: "kiln-spike", targets: ["KilnSpike"]),
        .executable(name: "crucible-gallery", targets: ["CrucibleGallery"]),
        .executable(name: "crucible", targets: ["CrucibleApp"]),
    ]
    let targets: [Target] = [
        .target(name: "CKiln", path: "linux/Sources/CKiln", linkerSettings: [.linkedLibrary("wayland-client"), .linkedLibrary("xkbcommon"),
                                                                             .linkedLibrary("xkbcommon-x11"), .linkedLibrary("xcb"), .linkedLibrary("xcb-xkb"),
                                                                             .linkedLibrary("xcb-randr"), .linkedLibrary("xcb-xinput")]),
        .systemLibrary(name: "CMPV", path: "linux/Sources/CMPV", pkgConfig: "mpv"),
        .systemLibrary(name: "CPlacebo", path: "linux/Sources/CPlacebo", pkgConfig: "libplacebo"),
        .systemLibrary(name: "CPangoCairo", path: "linux/Sources/CPangoCairo", pkgConfig: "pangocairo fontconfig"),
        .target(name: "CKilnText", dependencies: ["CPangoCairo"], path: "linux/Sources/CKilnText"),
        .systemLibrary(name: "CImageLibs", path: "linux/Sources/CImageLibs", pkgConfig: "libturbojpeg libpng libwebp librsvg-2.0"),
        .target(name: "CKilnImage", dependencies: ["CImageLibs"], path: "linux/Sources/CKilnImage", linkerSettings: [.linkedLibrary("gif")]),
        .target(name: "CKilnGPU", dependencies: ["CPlacebo", "CMPV"], path: "linux/Sources/CKilnGPU",
                linkerSettings: [.linkedLibrary("vulkan"), .linkedLibrary("wayland-client"), .linkedLibrary("xcb")]),
        .systemLibrary(name: "CAccessKit", path: "linux/Sources/CAccessKit", pkgConfig: "accesskit"),
        .systemLibrary(name: "CSDL", path: "linux/Sources/CSDL", pkgConfig: "sdl3"),
        .target(name: "CKilnPad", dependencies: ["CSDL"], path: "linux/Sources/CKilnPad"),
        .target(name: "Kiln", dependencies: ["CKiln", "CKilnGPU", "CKilnText", "CKilnImage", "CAccessKit", "CKilnPad"], path: "linux/Sources/Kiln",
                resources: [.copy("Resources/Fonts"), .copy("Resources/Symbols")]),
        .executableTarget(name: "KilnSpike", dependencies: ["Kiln", "CKiln"], path: "linux/Sources/KilnSpike"),
        .target(name: "CrucibleUI", dependencies: ["Kiln"], path: "linux/Sources/CrucibleUI", resources: [.copy("Resources/Brand")]),
        .executableTarget(name: "CrucibleGallery", dependencies: ["CrucibleUI", "Kiln"], path: "linux/Sources/CrucibleGallery"),
        .systemLibrary(name: "CLinuxLibs", path: "linux/Sources/CLinuxLibs", pkgConfig: "libsecret-1 libqrencode libsystemd libcurl openssl"),
        .target(name: "CLinuxServices", dependencies: ["CLinuxLibs"], path: "linux/Sources/CLinuxServices"),
        .target(name: "CrucibleDemo", dependencies: ["CrucibleCore", midgarCore], resources: [.copy("Data")]),
        .testTarget(name: "CrucibleDemoTests", dependencies: ["CrucibleDemo", "CrucibleCore"]),
        .target(name: "CrucibleWeb", dependencies: [linuxCrypto], path: "linux/Sources/CrucibleWeb"),
        .testTarget(name: "CrucibleWebTests", dependencies: ["CrucibleWeb"], path: "linux/Tests/CrucibleWebTests", resources: [.copy("Fixtures")]),
        .executableTarget(name: "CrucibleApp", dependencies: ["CrucibleCore", "CrucibleStats", "CrucibleDemo", "CrucibleUI", "CrucibleWeb", "Kiln", "CLinuxServices", "CLinuxLibs", midgarCore],
                          path: "linux/Sources/CrucibleApp", resources: [.copy("Resources/Localizable.xcstrings"), .copy("Resources/Web.xcstrings"), .copy("Resources/AI/aliases.json"), .copy("Resources/AI/watch.plan.v1.txt"),
                                                                        .copy("Resources/AI/watch.pick.v1.txt"), .copy("Resources/AI/recap.describe.v1.txt"), .copy("Resources/AI/livetv.about.v1.txt"), .copy("Resources/AI/scene.name.v1.txt"), .copy("Resources/AI/scene.episode.v1.txt"),
                                                                        .copy("Resources/AI/youtube-feeds.json"), .copy("Resources/AI/youtube.feed.plan.txt"), .copy("Resources/AI/youtube.feed.pick.txt")]),
        .testTarget(name: "KilnTests", dependencies: ["Kiln"], path: "linux/Tests/KilnTests", exclude: ["Fixtures"]),
        .testTarget(name: "CrucibleUITests", dependencies: ["CrucibleUI", "Kiln"], path: "linux/Tests/CrucibleUITests"),
        .testTarget(name: "CrucibleAppTests", dependencies: ["CrucibleApp", "CrucibleWeb", "CrucibleUI", "Kiln"], path: "linux/Tests/CrucibleAppTests"),
    ]
    return (products, targets)
}

if coreOnly {
    targets.append(.testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore", "CrucibleShelf", "CrucibleStats", linuxCrypto]))
} else if intelligenceOnly {
    targets += [intelligence, .testTarget(name: "CrucibleIntelligenceTests", dependencies: ["CrucibleIntelligence", "CrucibleCore"])]
} else {
    #if os(Linux)
    let client = linuxClient()
    products += client.products
    targets += client.targets
    targets.append(.testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore", "CrucibleShelf", "CrucibleStats", linuxCrypto]))
    #else
    products += [
        .library(name: "Crucible", targets: ["Crucible"]),
        .library(name: "CrucibleWidgets", targets: ["CrucibleWidgets"]),
        .library(name: "CrucibleShelf", targets: ["CrucibleShelf"]),
        .library(name: "CrucibleCore", targets: ["CrucibleCore"]),
        .library(name: "CrucibleMedia", targets: ["CrucibleMedia"]),
        .library(name: "CrucibleStats", targets: ["CrucibleStats"]),
        .library(name: "CrucibleDesign", targets: ["CrucibleDesign"]),
        .library(name: "CrucibleStatsUI", targets: ["CrucibleStatsUI"]),
        .library(name: "CrucibleActivity", targets: ["CrucibleActivity"]),
        .library(name: "CrucibleIntelligence", targets: ["CrucibleIntelligence"]),
    ]
    targets += [
        .target(name: "CrucibleActivity"),
        intelligence,
        .target(name: "CrucibleMedia", dependencies: ["CrucibleCore", midgarCore]),
        .target(name: "CrucibleDesign", dependencies: ["CrucibleCore", midgarCore, midgarUI], resources: [.process("Resources")]),
        .target(name: "CrucibleStatsUI", dependencies: ["CrucibleStats", "CrucibleDesign"]),
        .target(
            name: "Crucible",
            dependencies: [
                "CrucibleActivity",
                "CrucibleShelf",
                "CrucibleCore",
                "CrucibleMedia",
                "CrucibleStats",
                "CrucibleDesign",
                "CrucibleStatsUI",
                "CrucibleIntelligence",
                grdb,
                midgarCore,
                midgarUI,
                midgarStage,
                midgarBoardUI,
                midgarPortal,
            ],
            linkerSettings: iosStamp
        ),
        .target(
            name: "CrucibleWidgets",
            dependencies: ["CrucibleActivity", "CrucibleShelf"],
            linkerSettings: iosStamp + widgetKeep
        ),
    ]
    #if os(macOS)
    products += [
        .library(name: "CrucibleTV", targets: ["CrucibleTV"]),
        .library(name: "CrucibleTopShelf", targets: ["CrucibleTopShelf"]),
        .library(name: "CrucibleStore", targets: ["CrucibleStore"]),
        .library(name: "CrucibleEngine", targets: ["CrucibleEngine"]),
    ]
    dependencies.append(.package(url: "https://github.com/superuser404notfound/AetherEngine.git", exact: "8.0.0"))
    targets += [
        .target(name: "CrucibleEngine", dependencies: ["CrucibleCore", "CrucibleMedia", midgarCore, .product(name: "AetherEngine", package: "AetherEngine")]),
        .target(
            name: "CrucibleStore",
            dependencies: ["CrucibleCore", midgarCore, midgarCommerce, midgarCommerceUI, midgarBoardUI]
        ),
        .target(
            name: "CrucibleTV",
            dependencies: ["CrucibleCore", "CrucibleShelf", "CrucibleMedia", "CrucibleStats", "CrucibleDesign", "CrucibleStatsUI", "CrucibleIntelligence", midgarCore, midgarUI, midgarStage, midgarPortal]
        ),
        .target(name: "CrucibleTopShelf", dependencies: ["CrucibleCore", midgarCore]),
    ]
    #endif
    #endif
}

let package = Package(
    name: "Crucible",
    platforms: [
        .iOS("17.4"),
        .tvOS("17.4"),
        .macOS("14.4"),
    ],
    products: products,
    dependencies: dependencies,
    targets: targets
)
