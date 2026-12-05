import SpriteKit
import UIKit

enum HeroOutfit: String, CaseIterable, Identifiable {
    case sageGreen
    case dustyRose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sageGreen: "鼠尾草綠"
        case .dustyRose: "柔霧玫瑰粉"
        }
    }

    var assetNames: [String] {
        let suffix = self == .sageGreen ? "_sage_green" : ""
        return ["hero_torso_dress", "hero_arm_front", "hero_arm_back"].map { $0 + suffix }
    }
}

struct HeroOutfitPreference {
    static let key = "equippedOutfitID"
    let defaults: UserDefaults

    func restore(apply: (HeroOutfit) -> Bool) -> HeroOutfit? {
        if let value = defaults.string(forKey: Self.key),
           let saved = HeroOutfit(rawValue: value), saved != .dustyRose, apply(saved) {
            return saved
        }
        return apply(.dustyRose) ? .dustyRose : nil
    }

    func equip(_ outfit: HeroOutfit, apply: (HeroOutfit) -> Bool) -> Bool {
        guard apply(outfit) else { return false }
        defaults.set(outfit.rawValue, forKey: Self.key)
        return true
    }
}

@MainActor
final class HeroOutfitCatalog {
    static let shared = HeroOutfitCatalog()

    struct Piece {
        let image: UIImage
        let texture: SKTexture
    }

    private let loadImage: (String) -> UIImage?
    private var sets: [HeroOutfit: [String: Piece]] = [:]
    private var previews: [HeroOutfit: UIImage] = [:]

    init(loadImage: @escaping (String) -> UIImage? = { UIImage(named: $0) }) {
        self.loadImage = loadImage
    }

    func pieces(for outfit: HeroOutfit) -> [String: Piece]? {
        if let cached = sets[outfit] { return cached }
        var pieces: [String: Piece] = [:]
        for (key, name) in zip(HeroOutfit.dustyRose.assetNames, outfit.assetNames) {
            guard let image = loadImage(name), let cgImage = image.cgImage else { return nil }
            pieces[key] = Piece(image: image, texture: SKTexture(cgImage: cgImage))
        }
        sets[outfit] = pieces
        return pieces
    }

    func preview(for outfit: HeroOutfit) -> UIImage? {
        if let cached = previews[outfit] { return cached }
        guard let pieces = pieces(for: outfit),
              let image = CharacterRigNode.makeOutfitPreview(pieces) else { return nil }
        previews[outfit] = image
        return image
    }
}
