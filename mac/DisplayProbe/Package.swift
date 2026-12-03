// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DisplayProbe",
    platforms: [.macOS(.v13)],
    targets: [
        // Khai báo API riêng của Apple (CGVirtualDisplay). Không có .m thật,
        // runtime tự tìm class qua Objective-C.
        .target(
            name: "CGVirtualDisplayPrivate",
            path: "Sources/CGVirtualDisplayPrivate"
        ),
        .executableTarget(
            name: "DisplayProbe",
            dependencies: ["CGVirtualDisplayPrivate"],
            path: "Sources/DisplayProbe"
        ),
    ]
)
