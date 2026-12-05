import XCTest
import SpriteKit
import UIKit
import ImageIO
@testable import PetWalk

final class E2EPrivacyAndAssetAuditTests: XCTestCase {

    func test_Audit_F1_xcodeProjectTargetsDeploymentAndZeroThirdPartyDeps() throws {
        let root = RepoAuditHelper.repoRootURL()
        let pbxprojURL = root.appendingPathComponent("PetWalk.xcodeproj/project.pbxproj")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: pbxprojURL.path),
            "Missing project.pbxproj at \(pbxprojURL.path)"
        )

        let pbxproj = try String(contentsOf: pbxprojURL, encoding: .utf8)

        // Verify PetWalk (Application) and PetWalkTests (Unit Test Bundle) targets exist
        XCTAssertTrue(pbxproj.contains("/* PetWalk */"), "Missing PetWalk target in project.pbxproj")
        XCTAssertTrue(
            pbxproj.contains("productType = \"com.apple.product-type.application\";"),
            "Missing iOS Application productType for PetWalk"
        )
        XCTAssertTrue(pbxproj.contains("/* PetWalkTests */"), "Missing PetWalkTests target in project.pbxproj")
        XCTAssertTrue(
            pbxproj.contains("productType = \"com.apple.product-type.bundle.unit-test\";"),
            "Missing Unit Test Bundle productType for PetWalkTests"
        )

        // Verify deployment target >= 17.0 in all build configs
        let deploymentPattern = #"IPHONEOS_DEPLOYMENT_TARGET\s*=\s*([0-9]+(?:\.[0-9]+)?);"#
        let regex = try NSRegularExpression(pattern: deploymentPattern)
        let matches = regex.matches(in: pbxproj, range: NSRange(pbxproj.startIndex..., in: pbxproj))
        XCTAssertFalse(matches.isEmpty, "Expected IPHONEOS_DEPLOYMENT_TARGET entries in project.pbxproj")
        for match in matches {
            guard let range = Range(match.range(at: 1), in: pbxproj),
                  let version = Double(pbxproj[range]) else {
                XCTFail("Failed to parse IPHONEOS_DEPLOYMENT_TARGET version")
                continue
            }
            XCTAssertGreaterThanOrEqual(version, 17.0, "Deployment target must be >= 17.0, found \(version)")
        }

        // Verify zero third-party SPM / CocoaPods / Carthage references
        let forbiddenPbxTokens = [
            "XCRemoteSwiftPackageReference",
            "XCSwiftPackageProductDependency",
            "XCLocalSwiftPackageReference",
            "CoreLocation.framework",
            "EventKit.framework",
            "UserNotifications.framework"
        ]
        for token in forbiddenPbxTokens {
            XCTAssertFalse(pbxproj.contains(token), "Forbidden dependency or framework in pbxproj: \(token)")
        }

        let forbiddenManifestFiles = ["Package.swift", "Package.resolved", "Podfile", "Podfile.lock", "Cartfile"]
        for fileName in forbiddenManifestFiles {
            let fileURL = root.appendingPathComponent(fileName)
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: fileURL.path),
                "Forbidden third-party dependency manifest found: \(fileName)"
            )
        }
    }

    func test_Audit_F2_infoPlistAllowedKeysPresentAndForbiddenKeysAbsent() throws {
        let root = RepoAuditHelper.repoRootURL()
        let plistURL = root.appendingPathComponent("PetWalk/Info.plist")
        XCTAssertTrue(FileManager.default.fileExists(atPath: plistURL.path), "Missing PetWalk/Info.plist")

        let plistData = try Data(contentsOf: plistURL)
        let rawPlist = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        guard let diskDict = rawPlist as? [String: Any] else {
            XCTFail("PetWalk/Info.plist is not a dictionary")
            return
        }

        let bundleDict = Bundle.main.infoDictionary ?? [:]
        let dictionaries: [(source: String, dict: [String: Any])] = [
            ("PetWalk/Info.plist", diskDict),
            ("Bundle.main.infoDictionary", bundleDict)
        ]

        let allowedRequiredKeys = ["NSHealthShareUsageDescription", "NSMotionUsageDescription"]
        let placeholderTokens = ["TODO", "TBD", "FIXME", "placeholder"]

        for (source, dict) in dictionaries where !dict.isEmpty {
            for key in allowedRequiredKeys {
                let value = dict[key] as? String
                XCTAssertNotNil(value, "\(source) missing required key: \(key)")
                let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertGreaterThanOrEqual(
                    trimmed.count,
                    10,
                    "\(source) key \(key) description too short: '\(trimmed)'"
                )
                for token in placeholderTokens {
                    XCTAssertFalse(
                        trimmed.localizedCaseInsensitiveContains(token),
                        "\(source) key \(key) contains placeholder token '\(token)'"
                    )
                }
            }

            let forbiddenKeys = [
                "NSHealthUpdateUsageDescription",
                "NSLocationWhenInUseUsageDescription",
                "NSLocationAlwaysAndWhenInUseUsageDescription",
                "NSLocationAlwaysUsageDescription",
                "NSLocationUsageDescription",
                "NSLocationTemporaryUsageDescriptionDictionary",
                "NSCalendarsUsageDescription",
                "NSCalendarsFullAccessUsageDescription",
                "NSCalendarsWriteOnlyAccessUsageDescription",
                "NSRemindersUsageDescription",
                "NSContactsUsageDescription",
                "NSPhotoLibraryUsageDescription"
            ]
            for forbidden in forbiddenKeys {
                XCTAssertNil(dict[forbidden], "\(source) must NOT contain forbidden privacy key: \(forbidden)")
            }

            if let bgModes = dict["UIBackgroundModes"] as? [String] {
                XCTAssertFalse(bgModes.contains("remote-notification"), "\(source) must not declare remote-notification")
                XCTAssertFalse(bgModes.contains("location"), "\(source) must not declare location background mode")
            }
        }
    }

    func test_Audit_F2_entitlementsHealthKitReadOnlyAndNoForbiddenCapabilities() throws {
        let root = RepoAuditHelper.repoRootURL()
        let entitlementsURL = root.appendingPathComponent("PetWalk/PetWalk.entitlements")
        XCTAssertTrue(FileManager.default.fileExists(atPath: entitlementsURL.path), "Missing PetWalk.entitlements")

        let data = try Data(contentsOf: entitlementsURL)
        let raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = raw as? [String: Any] else {
            XCTFail("PetWalk.entitlements is not a dictionary")
            return
        }

        XCTAssertEqual(
            dict["com.apple.developer.healthkit"] as? Bool,
            true,
            "HealthKit entitlement must be enabled"
        )
        if let access = dict["com.apple.developer.healthkit.access"] as? [String] {
            XCTAssertTrue(access.isEmpty, "Unexpected restricted HealthKit access entitlements: \(access)")
        }

        let forbiddenKeys = [
            "aps-environment",
            "com.apple.developer.icloud-services",
            "com.apple.developer.icloud-container-identifiers"
        ]
        for key in forbiddenKeys {
            XCTAssertNil(dict[key], "Forbidden entitlement present: \(key)")
        }
        for key in dict.keys {
            XCTAssertFalse(key.contains("location"), "Forbidden location entitlement present: \(key)")
            XCTAssertFalse(key.contains("push"), "Forbidden push entitlement present: \(key)")
        }
    }

    func test_Audit_F1_F2_sourceFilesImportsAndForbiddenAPIs() throws {
        let swiftFiles = RepoAuditHelper.allProductionSwiftFiles()
        XCTAssertFalse(swiftFiles.isEmpty, "Expected Swift source files under PetWalk/")

        let allowedImports: Set<String> = [
            "SwiftUI",
            "SpriteKit",
            "SwiftData",
            "HealthKit",
            "CoreMotion",
            "Foundation",
            "UIKit",
            "Observation",
            "Combine"
        ]
        let forbiddenSymbols = [
            "CoreLocation",
            "CLLocationManager",
            "EventKit",
            "EKEventStore",
            "UserNotifications",
            "UNUserNotificationCenter",
            "WeatherKit",
            "URLSession"
        ]

        let importRegex = try NSRegularExpression(pattern: #"(?m)^\s*(?:@testable\s+)?import\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        let shareRegex = try NSRegularExpression(pattern: #"requestAuthorization\s*\(\s*toShare\s*:\s*([^,\)]+)"#)

        for fileURL in swiftFiles {
            let rawSource = try String(contentsOf: fileURL, encoding: .utf8)
            let stripped = RepoAuditHelper.stripSwiftComments(from: rawSource)

            let importMatches = importRegex.matches(
                in: stripped,
                range: NSRange(stripped.startIndex..., in: stripped)
            )
            for match in importMatches {
                guard let range = Range(match.range(at: 1), in: stripped) else { continue }
                let moduleName = String(stripped[range])
                XCTAssertTrue(
                    allowedImports.contains(moduleName),
                    "Disallowed import '\(moduleName)' in \(fileURL.lastPathComponent)"
                )
            }

            for symbol in forbiddenSymbols {
                XCTAssertFalse(
                    stripped.contains(symbol),
                    "Forbidden API/framework symbol '\(symbol)' found in \(fileURL.lastPathComponent)"
                )
            }

            let shareMatches = shareRegex.matches(
                in: stripped,
                range: NSRange(stripped.startIndex..., in: stripped)
            )
            for match in shareMatches {
                guard let range = Range(match.range(at: 1), in: stripped) else { continue }
                let toShareArg = stripped[range].trimmingCharacters(in: .whitespacesAndNewlines)
                let isEmptyShareSet = (toShareArg == "[]" || toShareArg == "Set()" || toShareArg == "Set<HKSampleType>()")
                XCTAssertTrue(
                    isEmptyShareSet,
                    "HealthKit requestAuthorization(toShare:) must pass empty share set in \(fileURL.lastPathComponent), found '\(toShareArg)'"
                )
            }
        }
    }

    func test_Audit_F19_all38AssetImagesetsExistWithValidContentsJson() throws {
        let assetsRoot = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Resources/Assets.xcassets")
        XCTAssertTrue(FileManager.default.fileExists(atPath: assetsRoot.path), "Missing Assets.xcassets")

        let discovered = RepoAuditHelper.findImagesetDirectories(under: assetsRoot)
        XCTAssertEqual(discovered.count, 20, "Expected exactly 20 .imageset bundles (excluding AppIcon.appiconset)")

        for assetName in RepoAuditHelper.requiredAssetNames {
            guard let imagesetURL = discovered[assetName] else {
                XCTFail("Missing .imageset for required asset: \(assetName)")
                continue
            }

            let contentsURL = imagesetURL.appendingPathComponent("Contents.json")
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: contentsURL.path),
                "Missing Contents.json in \(assetName).imageset"
            )

            let jsonData = try Data(contentsOf: contentsURL)
            let parsed = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            let images = parsed?["images"] as? [[String: Any]] ?? []
            let filenames = images.compactMap { $0["filename"] as? String }.filter { !$0.isEmpty }
            XCTAssertFalse(filenames.isEmpty, "No PNG filename declared in \(assetName).imageset/Contents.json")

            for filename in filenames {
                let pngURL = imagesetURL.appendingPathComponent(filename)
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: pngURL.path),
                    "Referenced image file missing on disk: \(pngURL.path)"
                )
            }
        }
    }

    func test_Audit_F19_all38PNGsHaveValidAlphaAndDimensions() throws {
        let assetsRoot = RepoAuditHelper.repoRootURL().appendingPathComponent("PetWalk/Resources/Assets.xcassets")
        let discovered = RepoAuditHelper.findImagesetDirectories(under: assetsRoot)

        let validAlphaInfos: Set<CGImageAlphaInfo> = [
            .premultipliedLast,
            .premultipliedFirst,
            .last,
            .first,
            .alphaOnly
        ]

        for assetName in RepoAuditHelper.requiredAssetNames {
            guard let imagesetURL = discovered[assetName] else {
                XCTFail("Missing .imageset: \(assetName)")
                continue
            }
            let contentsURL = imagesetURL.appendingPathComponent("Contents.json")
            let jsonData = try Data(contentsOf: contentsURL)
            let parsed = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            let images = parsed?["images"] as? [[String: Any]] ?? []
            guard let filename = images.compactMap({ $0["filename"] as? String }).first else {
                XCTFail("Missing filename in \(assetName).imageset/Contents.json")
                continue
            }
            let pngURL = imagesetURL.appendingPathComponent(filename)
            guard let imageSource = CGImageSourceCreateWithURL(pngURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
                XCTFail("Failed to decode CGImage for \(pngURL.path)")
                continue
            }

            XCTAssertGreaterThan(cgImage.width, 0, "\(assetName) width must be > 0")
            XCTAssertGreaterThan(cgImage.height, 0, "\(assetName) height must be > 0")
            XCTAssertEqual(
                validAlphaInfos.contains(cgImage.alphaInfo), !["bg_forest_default", "bg_christmas_woodland"].contains(assetName),
                "\(assetName) has unexpected alpha format (got alphaInfo=\(cgImage.alphaInfo.rawValue))"
            )

            if assetName == "bg_far" || assetName == "bg_mid" {
                XCTAssertGreaterThanOrEqual(cgImage.width, 512, "\(assetName) width must be >= 512")
                XCTAssertGreaterThan(cgImage.width, cgImage.height, "\(assetName) must be landscape (width > height)")
            } else if assetName == "bg_fore" {
                XCTAssertGreaterThanOrEqual(cgImage.width, 512, "bg_fore width must be >= 512")
                XCTAssertGreaterThan(cgImage.width, cgImage.height, "bg_fore must be landscape (width > height)")
            } else if ["bg_forest_default", "bg_christmas_woodland"].contains(assetName) {
                XCTAssertGreaterThan(cgImage.height, cgImage.width, "Default forest must be portrait")
            } else if assetName == "holiday_christmas_particle" {
                XCTAssertEqual(cgImage.width, cgImage.height, "holiday_christmas_particle should be square")
                XCTAssertGreaterThanOrEqual(cgImage.width, 16, "holiday_christmas_particle must be >= 16px")
            }
        }
    }

    func test_Audit_F19_all38AssetsLoadViaSKTextureInAppBundle() {
        for assetName in RepoAuditHelper.requiredAssetNames {
            XCTAssertNotNil(
                UIImage(named: assetName, in: .main, compatibleWith: nil),
                "UIImage(named:) returned nil for \(assetName)"
            )
            let texture = SKTexture(imageNamed: assetName)
            let texSize = texture.size()
            XCTAssertGreaterThan(texSize.width, 1.0, "SKTexture width invalid for \(assetName)")
            XCTAssertGreaterThan(texSize.height, 1.0, "SKTexture height invalid for \(assetName)")
            let cgImage = texture.cgImage()
            XCTAssertGreaterThan(cgImage.width, 1, "SKTexture cgImage invalid for \(assetName)")
        }
    }
}
