import XCTest
import UIKit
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
        // Pet Egg (1)
        "pet_rabbit_mix_egg",
        // Rabbit 4 Stages x 5 Parts (20)
        "pet_rabbit_mix_juvenile_body",
        "pet_rabbit_mix_juvenile_head",
        "pet_rabbit_mix_juvenile_leg_back",
        "pet_rabbit_mix_juvenile_leg_front",
        "pet_rabbit_mix_juvenile_tail",
        "pet_rabbit_mix_youth_body",
        "pet_rabbit_mix_youth_head",
        "pet_rabbit_mix_youth_leg_back",
        "pet_rabbit_mix_youth_leg_front",
        "pet_rabbit_mix_youth_tail",
        "pet_rabbit_mix_prime_body",
        "pet_rabbit_mix_prime_head",
        "pet_rabbit_mix_prime_leg_back",
        "pet_rabbit_mix_prime_leg_front",
        "pet_rabbit_mix_prime_tail",
        "pet_rabbit_mix_final_body",
        "pet_rabbit_mix_final_head",
        "pet_rabbit_mix_final_leg_back",
        "pet_rabbit_mix_final_leg_front",
        "pet_rabbit_mix_final_tail",
        // Backgrounds (5)
        "bg_far",
        "bg_mid",
        "bg_fore",
        "bg_forest_default",
        "fg_forest_shared",
        // December Holiday (3)
        "holiday_christmas_particle",
        "holiday_christmas_prop_1",
        "holiday_christmas_prop_2"
    ]

    func testRequiredAssetCountIs36() {
        XCTAssertEqual(requiredAssetNames.count, 36)
    }

    func testAllRequiredAssetsLoadFromHostBundle() {
        for name in requiredAssetNames {
            XCTAssertNotNil(
                UIImage(named: name, in: .main, compatibleWith: nil),
                "Missing image asset in PetWalk main bundle: \(name)"
            )
        }
    }
}
