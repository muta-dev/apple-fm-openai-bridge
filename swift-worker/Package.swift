// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AppleFMWorker",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "fm-worker", targets: ["FMWorker"])
    ],
    targets: [
        .executableTarget(
            name: "FMWorker"
        )
    ]
)
