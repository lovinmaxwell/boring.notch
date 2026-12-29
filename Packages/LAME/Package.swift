// swift-tools-version:5.9
//
// LAME 4.1 (LGPL-2.0-or-later), the MP3 encoding library only, built from the
// unmodified official source release. See README.md for the source and checksums.

import PackageDescription

let package = Package(
    name: "LAME",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LAME", targets: ["CLAME"]),
    ],
    targets: [
        .target(
            name: "CLAME",
            path: "Sources/CLAME",
            publicHeadersPath: "include",
            cSettings: [
                .define("HAVE_CONFIG_H"),
                .headerSearchPath("."),
            ]
        ),
    ]
)
