import XCTest
import UIKit
import SpriteKit
import SwiftUI
@testable import PetWalk

final class PetWalkSmokeTests: XCTestCase {
    private let requiredAssetNames: [String] = [
        // Hero (7)
        "hero_hair_back",
        "hero_leg_back",
        "hero_arm_back",
        "hero_torso_dress",
        "hero_leg_front",
        "hero_head_face",
        "hero_arm_front",
        "hero_torso_dress_sage_green",
        "hero_arm_front_sage_green",
        "hero_arm_back_sage_green",
        // Backgrounds (7)
        "bg_far",
        "bg_mid",
        "bg_fore",
        "bg_forest_default",
        "fg_forest_shared",
        "bg_christmas_woodland",
        "fg_christmas_snow",
        // December Holiday (3)
        "holiday_christmas_particle",
        "holiday_christmas_prop_1",
        "holiday_christmas_prop_2"
    ]

    func testRequiredAssetCountIs20() {
        XCTAssertEqual(requiredAssetNames.count, 20)
    }

    func testAllRequiredAssetsLoadFromHostBundle() {
        for name in requiredAssetNames {
            XCTAssertNotNil(
                UIImage(named: name, in: .main, compatibleWith: nil),
                "Missing image asset in PetWalk main bundle: \(name)"
            )
        }
    }

    func testWardrobePreferenceRestoresAndOnlyWritesAfterSuccessfulApply() throws {
        let suite = "wardrobe-tests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = HeroOutfitPreference(defaults: defaults)
        let key = HeroOutfitPreference.key

        XCTAssertEqual(preference.restore { $0 == .dustyRose }, .dustyRose)
        XCTAssertNil(defaults.string(forKey: key))
        defaults.set("unknown", forKey: key)
        XCTAssertEqual(preference.restore { $0 == .dustyRose }, .dustyRose)
        XCTAssertEqual(defaults.string(forKey: key), "unknown")
        XCTAssertTrue(preference.equip(.sageGreen) { $0 == .sageGreen })
        XCTAssertEqual(preference.restore { _ in true }, .sageGreen)
        XCTAssertEqual(preference.restore { $0 == .dustyRose }, .dustyRose)
        XCTAssertNil(preference.restore { _ in false })
        XCTAssertFalse(preference.equip(.dustyRose) { _ in false })
        XCTAssertEqual(defaults.string(forKey: key), "sageGreen")
    }

    @MainActor
    func testWardrobeChangesCompleteSetWithoutRebuildingRig() throws {
        let catalog = HeroOutfitCatalog()
        let rig = CharacterRigNode()
        XCTAssertTrue(rig.applyOutfit(.dustyRose, catalog: catalog))
        rig.updateAnimation(for: .moving)

        let names = HeroOutfit.dustyRose.assetNames
        let parts = try names.map { try XCTUnwrap(rig.childNode(withName: $0) as? SKSpriteNode) }
        let before = parts.map(\.texture)
        let shared = rig.children.filter { !names.contains($0.name ?? "") }.compactMap { $0 as? SKSpriteNode }
        XCTAssertEqual(shared.count, 4)
        let sharedTextures = shared.map(\.texture)

        var missingPart: String? = "hero_arm_front_sage_green"
        let incomplete = HeroOutfitCatalog { name in
            name == missingPart ? nil : UIImage(named: name)
        }
        XCTAssertFalse(rig.applyOutfit(.sageGreen, catalog: incomplete))
        XCTAssertEqual(rig.currentOutfit, .dustyRose)
        XCTAssertTrue(zip(parts.map(\.texture), before).allSatisfy { $0 === $1 })

        missingPart = nil
        XCTAssertTrue(rig.applyOutfit(.sageGreen, catalog: incomplete))
        XCTAssertEqual(rig.currentOutfit, .sageGreen)
        XCTAssertTrue(zip(parts.map(\.texture), before).allSatisfy { $0 !== $1 })
        XCTAssertTrue(zip(shared.map(\.texture), sharedTextures).allSatisfy { $0 === $1 })
        for (name, part) in zip(names, parts) {
            XCTAssertTrue(rig.childNode(withName: name) === part)
            XCTAssertTrue(part.hasActions())
        }
        let sameOutfit = parts.map(\.texture)
        XCTAssertTrue(rig.applyOutfit(.sageGreen, catalog: catalog))
        XCTAssertTrue(zip(parts.map(\.texture), sameOutfit).allSatisfy { $0 === $1 })
        XCTAssertEqual(rig.currentMotionState, .moving)
    }

    @MainActor
    func testWardrobeKeepsOutfitWhenSceneryAndMotionChange() throws {
        let scene = WalkScene(size: CGSize(width: 393, height: 852))
        let rig = try XCTUnwrap(scene.childNode(withName: "hero") as? CharacterRigNode)
        XCTAssertTrue(scene.applyOutfit(.sageGreen))
        let dress = try XCTUnwrap(rig.childNode(withName: "hero_torso_dress") as? SKSpriteNode)
        let texture = try XCTUnwrap(dress.texture)
        scene.update(motionState: .moving, holidayTheme: nil, activePet: nil)
        XCTAssertEqual(rig.currentMotionState, .moving)
        scene.update(motionState: .idle, holidayTheme: .christmas, activePet: nil)
        XCTAssertEqual(rig.currentMotionState, .idle)
        XCTAssertEqual(rig.currentOutfit, .sageGreen)
        XCTAssertTrue(dress.texture === texture)
        XCTAssertTrue(scene.applyOutfit(.dustyRose))
        XCTAssertEqual(rig.currentOutfit, .dustyRose)
        XCTAssertFalse(dress.texture === texture)
    }

    @MainActor
    func testWardrobePreviewSnapshots() throws {
        for outfit in HeroOutfit.allCases {
            let catalog = HeroOutfitCatalog.shared
            let image = try XCTUnwrap(catalog.preview(for: outfit))
            XCTAssertTrue(image === catalog.preview(for: outfit))
            let view = WalkToolsView(equippedOutfit: .constant(outfit), applyOutfit: { _ in true })
                .environment(\.colorScheme, outfit == .sageGreen ? .dark : .light)
            let (window, controller) = E2ETestSupport.host(view)
            let rendered = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: rendered)
            attachment.name = "wardrobe-\(outfit.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
    }

}
