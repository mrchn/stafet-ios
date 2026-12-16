// swift-tools-version: 5.9
// Package.swift stafet-ios
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath)
	.deletingLastPathComponent()
	.path

let package = Package(
	name: "Stafet",
	platforms: [.iOS("27.0")],
	products: [
		.library(name: "Stafet", targets: ["Stafet"])
	],
	targets: [
		.target(
			name: "CStafet", publicHeadersPath: "include"
		),
		.target(
			name: "Stafet",
			dependencies: ["CStafet"],
			linkerSettings: [
				.unsafeFlags(
					["-L", root + "/crypto/lib"],
					.when(platforms: [.iOS])
				),
				.linkedLibrary(
					"stafet_crypto",
					.when(platforms: [.iOS])
				),
				.linkedFramework(
					"Security",
					.when(platforms: [.iOS])
				),
				.linkedFramework(
					"CoreFoundation",
					.when(platforms: [.iOS])
				),
				.linkedLibrary(
					"iconv",
					.when(platforms: [.iOS])
				)
			]
		),
		.testTarget(
			name: "StafetTests",
			dependencies: ["Stafet"]
		)
])
