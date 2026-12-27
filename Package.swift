// swift-tools-version: 6.2
//
//  Package.swift
//  CoreFoundationKit
//
//  Copyright (c) 2026 Kang Jaehong
//  SPDX-License-Identifier: Apache-2.0
//

import PackageDescription

let commonSwiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ApproachableConcurrency"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .strictMemorySafety(),
]

let package = Package(
    name: "CoreFoundationKit",
    // Darwin alone: what this reads is the CoreFoundation the Objective-C runtime is bridged to,
    // and no other platform has one. A package that builds elsewhere depends on this under
    // `.when(platforms:)`. The floor is the lowest of the packages that read through it.
    platforms: [
        .macOS(.v12),
        .macCatalyst(.v15),
        .iOS(.v15),
        .tvOS(.v15),
        .watchOS(.v8),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "CoreFoundationKit",
            targets: ["CoreFoundationKit"]
        ),
    ],
    targets: [
        .target(
            name: "CoreFoundationKit",
            // `Lifetimes` is what lets a value that borrows from a collection say so: the
            // initializer of a type that cannot escape has to name what it depends on, and the
            // attribute that names it is behind this feature. The standard library is built
            // with it, and so is swift-foundation. It is asked for here alone: a module that
            // uses what this one declares does not need it, and the tests are built without it
            // to hold that.
            swiftSettings: commonSwiftSettings + [
                .enableExperimentalFeature("Lifetimes"),
            ],
        ),
        .testTarget(
            name: "CoreFoundationKitTests",
            dependencies: ["CoreFoundationKit"],
            swiftSettings: commonSwiftSettings,
        ),
    ]
)
