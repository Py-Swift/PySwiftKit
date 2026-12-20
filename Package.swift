// swift-tools-version: 6.2
import Foundation
import PackageDescription
import CompilerPluginSupport

let env = ProcessInfo.processInfo.environment

let local = true
let localGenerators = true
let dev_mode = true

enum PythonMode {
    case pip
    case android
    case development
    case pip_development
    case normal
    
    static let shared = Self.current()
    
    static func current() -> Self {
        if env["PSK_DEVELOPMENT"] == "1" {
            if env["PIP_MODE"] == "1" { return .pip_development }
            return .development
        }
        if env["PIP_MODE"] == "1" { return .pip }
        if env["SWIFT_ANDROID_HOME"] != nil { return .android }
        return .normal
    }
    
    var _cSettings: [CSetting] {
        switch self {
        case .pip:
            [.define("PIP_MODE")]
        case .android:
            [.define("PIP_MODE")]
        case .development:
            []
        case .pip_development:
            []
        case .normal:
            []
        }
    }
    
    static var cSettings: [CSetting] { shared._cSettings }
    
    var _linkerSettings: [LinkerSetting] {
        switch self {
        case .pip:
            []
        case .android:
            []
        case .development:
            []
        case .pip_development:
            []
        case .normal:
            [.linkedFramework("Python")]
        }
    }
    
    static var linkerSettings: [LinkerSetting] { shared._linkerSettings }
    
    var _swiftSettings: [SwiftSetting] {
        switch self {
        case .pip:
            [.define("PIP_MODE")]
        case .android:
            []
        case .development:
            []
        case .pip_development:
            [.define("PIP_MODE")]
        case .normal:
            []
        }
    }
    
    static var swiftSettings: [SwiftSetting] { shared._swiftSettings }
}

let pipMode   = env["PIP_MODE"] == "1"
let frameworkMode = env["FRAMEWORK_MODE"] == "1"
let isAndroid = env["SWIFT_ANDROID_HOME"] != nil

// `local` alone isn't enough on its own: a cibuildwheel/manylinux container
// only ever has this one repo mounted (as /project), never its siblings, so
// the "../CPython" path SwiftPM would resolve to plain doesn't exist there —
// "the package at '/CPython' cannot be accessed". Checking that the sibling
// checkout is actually present is what lets host builds keep using it
// (fast local iteration, no push required) while a container build falls
// back to git automatically instead of failing outright.
let packageDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .standardized
let localCPythonPath = packageDirectory
    .appendingPathComponent("../CPython")
    .standardized.path

// The sibling being there is not enough either. When another package depends
// on PySwiftKit by URL, SwiftPM checks both out side by side, as
// .build/checkouts/PySwiftKit and .build/checkouts/CPython, so "../CPython"
// exists there too. Taken as a path dependency it clashes with the very
// checkout it points at, and that package cannot be resolved at all:
// "exhausted attempts to resolve the dependencies graph, with the following
// dependencies unresolved: 'cpython' at .../.build/checkouts/CPython".
// A sibling inside SwiftPM's checkouts directory is not a local working copy.
let isSwiftPMCheckout = packageDirectory.deletingLastPathComponent().lastPathComponent == "checkouts"

let CPython: Package.Dependency = if local && !isSwiftPMCheckout && FileManager.default.fileExists(atPath: localCPythonPath) {
    .package(path: "../CPython")
} else {
   // .package(url: "https://github.com/py-swift/CPython", .upToNextMajor(from: .init(313, 8, 0)))
    .package(url: "https://github.com/py-swift/CPython", branch: "master")
}

var platforms: [SupportedPlatform] = [
    .iOS(.v13),
    .macOS(.v11)
]

let PySwiftGenerators: Package.Dependency = localGenerators
    ? .package(path: "../PySwiftGenerators")
    : .package(url: "https://github.com/Py-Swift/PySwiftGenerators", from: "0.0.0")

let dependencies: [Package.Dependency] = [
    CPython,
    .package(url: "https://github.com/apple/swift-docc-plugin", from: "1.1.0"),
    //PySwiftGenerators,
    .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "603.0.0"),
]

func package_targets() -> [Target] {
    [
        .target(
            name: "CPySwiftObject",
            dependencies: ["CPython"],
            path: "Sources/CPySwiftObject",
            publicHeadersPath: ".",
            cSettings: PythonMode.cSettings,
            //swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PySerializing",
            dependencies: ["CPython", "PySwiftKit"],
            //swiftSettings: [.swiftLanguageMode(.v5)]
            swiftSettings:  [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
        .target(
            name: "PySwiftKit",
            dependencies: [
                .product(name: "CPython", package: "CPython"),
                "CPySwiftObject",
                "PyProtocols",
                "PyWrapperInfo"
            ],
            //swiftSettings: [.swiftLanguageMode(.v5)] + PythonMode.swiftSettings
            swiftSettings: PythonMode.swiftSettings + [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
        .target(
            name: "PySwiftConcurrency",
            dependencies: [
                .product(name: "CPython", package: "CPython"),
                "CPySwiftObject",
                "PyProtocols",
                "PySwiftKit",
                "PySerializing"
            ],
            //swiftSettings: [.swiftLanguageMode(.v5)]
            swiftSettings: PythonMode.swiftSettings
        ),
        .target(
            name: "PyWrapperInfo",
            dependencies: [],
            path: "Sources/PyWrapperInfo",
            //swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PyProtocols",
            dependencies: ["CPython"],
            //swiftSettings: [.swiftLanguageMode(.v5)] + PythonMode.swiftSettings
            swiftSettings:  PythonMode.swiftSettings
        ),
        .target(
            name: "PySwiftWrapper",
            dependencies: [
                "PyWrapperInfo",
                "CPython",
                "PySerializing",
                "PyProtocols",
                "PySwiftConcurrency",
                "PySwiftGenerators"
                //.product(name: "PySwiftGenerators", package: "PySwiftGenerators"),
                //.product(name: "SwiftSyntaxWrapper", package: "PySwiftGenerators"),
            ],
            //swiftSettings: [.swiftLanguageMode(.v5)] + PythonMode.swiftSettings
            swiftSettings:  PythonMode.swiftSettings
        ),
        .target(
            name: "PyWrapperInternal",
            dependencies: [
                //"SwiftSyntaxWrapper",
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                "PyWrapperInfo",
            ],
        ),
        .macro(
            name: "PySwiftGenerators",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                //"SwiftSyntaxWrapper",
                "PyWrapperInfo",
                "PyWrapperInternal",
            ],
            swiftSettings: PythonMode.swiftSettings
        ),
    ]
}

func get_targets() -> [Target] {
    var targets = package_targets()
    targets.append(
        .executableTarget(
            name: "PSKTest",
            dependencies: [
                "PySwiftKit", "PySerializing", "PySwiftWrapper",
            ],
            //swiftSettings: PythonMode.swiftSettings + [.swiftLanguageMode(.v5)]
            swiftSettings:  PythonMode.swiftSettings
        )
    )
    add_test_targets(&targets)
    return targets
}

func add_test_targets(_ targets: inout [Target]) {
    targets.append(.testTarget(
        name: "PyTests",
        dependencies: ["CPython", "PySwiftKit", "PySerializing", "PySwiftConcurrency", "PySwiftWrapper"],
        resources: [.copy("python3.13"), .copy("pyswiftwrapper_tests.py")],
        //swiftSettings: [.swiftLanguageMode(.v5)]
    ))
}

func get_products() -> [Product] {
    var products = [Product]()
    products.add_library("PySerializing")
    products.add_library("PySwiftWrapper")
    products.add_library("PySwiftKitStatic", targets: ["PySwiftKit", "PySerializing", "PySwiftConcurrency", "PySwiftWrapper"])
    products.add_library("PySwiftKit", targets: ["PySwiftKit", "PySerializing", "PySwiftConcurrency", "PySwiftWrapper"], type: .dynamic)
    products.append(.executable(name: "PSKTest", targets: ["PSKTest"]))
    return products
}

let package = Package(
    name: "PySwiftKit",
    platforms: platforms,
    products: get_products(),
    dependencies: dependencies,
    targets: get_targets()
)

extension Array where Element == Product {
    mutating func add_library(_ name: String, targets: [String], type: Product.Library.LibraryType? = nil) {
        append(.library(name: name, type: type, targets: targets))
    }
    mutating func add_library(_ name: String, type: Product.Library.LibraryType? = nil) {
        add_library(name, targets: [name], type: type)
    }
}
