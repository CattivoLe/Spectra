// swift-tools-version: 6.0
import PackageDescription

// Summary storage (SQLite under iOS Data Protection), model downloads and web search (with page reading) for the
// Assistant tab. Plain GRDB, no SQLCipher: the app ships no encryption of its own (see ChatStore).
let package = Package(
    name: "LocalChatKit",
    platforms: [.iOS("18.0")],
    products: [
        .library(name: "LocalChatKit", targets: ["LocalChatKit"]),
    ],
    dependencies: [
        .package(path: "../LocalChatEngine"),
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.0"),
        // Parses the HTML of pages found on the web, to pull out their main text.
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.3"),
    ],
    targets: [
        .target(
            name: "LocalChatKit",
            dependencies: [
                .product(name: "LocalChatEngine", package: "LocalChatEngine"),
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "SwiftSoup", package: "SwiftSoup"),
            ]
        ),
    ]
)
