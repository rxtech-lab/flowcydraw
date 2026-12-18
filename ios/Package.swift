// swift-tools-version: 6.3
import PackageDescription

let modules: [(String, [Target.Dependency])] = [
  ("DrawingCore", []),
  ("DrawingRenderer", ["DrawingCore"]),
  ("DrawingEditor", ["DrawingCore", "DrawingRenderer"]),
  ("DrawingDocuments", ["DrawingCore", "DrawingRenderer"]),
  ("DrawingProjects", ["DrawingCore", "DrawingDocuments"]),
  ("DrawingThumbnails", ["DrawingCore", "DrawingRenderer", "DrawingDocuments"]),
  (
    "DrawingCollaboration",
    [
      "DrawingCore", "DrawingEditor", "DrawingRenderer",
      .product(name: "RxAuthSwift", package: "RxAuthSwift"),
      .product(name: "RxAuthSwiftUI", package: "RxAuthSwift"),
    ]
  ),
  (
    "DrawingAgent",
    ["DrawingCore", "DrawingCollaboration", .product(name: "RxAgentSDK", package: "RxAgentSDK")]
  ),
  (
    "DrawingUI",
    [
      "DrawingCore", "DrawingEditor", "DrawingRenderer", "DrawingDocuments", "DrawingProjects",
      "DrawingThumbnails", "DrawingAgent", "DrawingCollaboration",
      .product(name: "MotionSwiftUI", package: "MotionSwift"),
    ]
  ),
]
let package = Package(
  name: "FlowcyDrawKit", platforms: [.macOS(.v26), .iOS(.v26)],
  products: modules.map { .library(name: $0.0, targets: [$0.0]) },
  dependencies: [
    .package(url: "https://github.com/rxtech-lab/MotionSwift.git", exact: "1.4.0"),
    .package(url: "https://github.com/rxtech-lab/RxAuthSwift.git", exact: "1.3.3"),
    .package(
      url: "https://github.com/rxtech-lab/RxAgentSDK.git",
      revision: "c32ca7a5edcac5efb16b2694a62ec844be40da02")
  ],
  targets: modules.map {
    .target(
      name: $0.0, dependencies: $0.1, path: "Packages/" + $0.0,
      resources: $0.0 == "DrawingRenderer" ? [.process("Fonts")] :
        $0.0 == "DrawingAgent" ? [.process("drawing-tools.json")] : [])
  } + [
    .testTarget(
      name: "DrawingTests", dependencies: modules.map { .byName(name: $0.0) }, path: "Tests")
  ])
