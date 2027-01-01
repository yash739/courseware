// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Courseware", platforms: [.macOS("26.0")],
                      targets: [.executableTarget(name: "Courseware", path: "Sources/Courseware")])
