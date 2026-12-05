import Foundation
import SpriteKit
#if canImport(UIKit)
import UIKit
#endif

final class CharacterRigNode: SKNode {
    static let defaultRigScale: CGFloat = 0.5
    static let shoeSoleOffsetUnscaled: CGFloat = -222.0

    private enum Part: String {
        case hairBack = "hair_back"
        case legBack = "leg_back"
        case legFront = "leg_front"
        case armBack = "arm_back"
        case torsoDress = "torso_dress"
        case headFace = "head_face"
        case armFront = "arm_front"

        var assetName: String { "hero_\(rawValue)" }
    }

    private struct PartSpec {
        let part: Part
        let anchor: CGPoint
        let joint: CGPoint
        let size: CGSize
        // Leg joints sit above their textures so the upper legs can stay behind the skirt.
        var hipInset: CGFloat = 0
    }

    private static let partSpecs: [PartSpec] = [
        PartSpec(part: .hairBack, anchor: CGPoint(x: 0.65, y: 0.85),
                 joint: CGPoint(x: 8, y: 175), size: CGSize(width: 220, height: 300)),
        PartSpec(part: .legBack, anchor: CGPoint(x: 43.0 / 90.0, y: 1),
                 joint: CGPoint(x: 8, y: -52), size: CGSize(width: 90, height: 140), hipInset: 26),
        PartSpec(part: .legFront, anchor: CGPoint(x: 39.0 / 90.0, y: 1),
                 joint: CGPoint(x: -8, y: -55), size: CGSize(width: 90, height: 140), hipInset: 27),
        PartSpec(part: .armBack, anchor: CGPoint(x: 38.0 / 70.0, y: 134.0 / 150.0),
                 joint: CGPoint(x: 26, y: 63), size: CGSize(width: 70, height: 150)),
        PartSpec(part: .torsoDress, anchor: CGPoint(x: 0.50, y: 0.50),
                 joint: .zero, size: CGSize(width: 190, height: 230)),
        PartSpec(part: .headFace, anchor: CGPoint(x: 0.48, y: 0.15),
                 joint: CGPoint(x: 1, y: 74), size: CGSize(width: 180, height: 190)),
        PartSpec(part: .armFront, anchor: CGPoint(x: 39.0 / 76.0, y: 148.0 / 160.0),
                 joint: CGPoint(x: -20, y: 66), size: CGSize(width: 76, height: 160))
    ]

    private static let animationKey = "character_rig_motion"
    private static let strideAngle: CGFloat = 0.34
    private static let heelWarps = makeHeelWarps()

    private(set) var currentMotionState: MotionState?
    private(set) var currentOutfit: HeroOutfit?
    private var parts: [Part: SKSpriteNode] = [:]

    override init() {
        super.init()
        setScale(Self.defaultRigScale)
        buildParts()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        setScale(Self.defaultRigScale)
        buildParts()
    }

    func updateAnimation(for state: MotionState) {
        guard currentMotionState != state else { return }
        currentMotionState = state

        for spec in Self.partSpecs {
            guard let sprite = parts[spec.part] else { continue }
            sprite.removeAllActions()
            Self.setPose(of: sprite, spec: spec, bodyAngle: 0, bodyLift: 0, swing: 0, strength: 0, moving: false)
            let moving = state == .moving
            let cycle: TimeInterval = moving ? 0.64 : 2.2
            let loop = SKAction.customAction(withDuration: cycle) { node, elapsed in
                guard let sprite = node as? SKSpriteNode else { return }
                let phase = 2 * .pi * elapsed / cycle
                let swing = moving ? cos(phase) : sin(phase)
                let lift = moving ? 2 * (1 - cos(2 * phase)) : 1 - cos(phase)
                Self.setPose(of: sprite, spec: spec, bodyAngle: moving ? -0.03 : 0,
                             bodyLift: lift, swing: swing, strength: 1, moving: moving)
            }
            let repeatLoop = SKAction.repeatForever(loop)
            if moving {
                let entrance = SKAction.customAction(withDuration: 0.16) { node, elapsed in
                    guard let sprite = node as? SKSpriteNode else { return }
                    let strength = min(1, elapsed / 0.16)
                    Self.setPose(of: sprite, spec: spec, bodyAngle: -0.03 * strength,
                                 bodyLift: 0, swing: 1, strength: strength, moving: true)
                }
                sprite.run(.sequence([entrance, repeatLoop]), withKey: Self.animationKey)
            } else {
                sprite.run(repeatLoop, withKey: Self.animationKey)
            }
        }
    }

    @MainActor
    func applyOutfit(_ outfit: HeroOutfit, catalog: HeroOutfitCatalog) -> Bool {
        if currentOutfit == outfit { return true }
        guard let pieces = catalog.pieces(for: outfit),
              let torso = parts[.torsoDress], let front = parts[.armFront], let back = parts[.armBack],
              let dressTexture = pieces[Part.torsoDress.assetName]?.texture,
              let frontTexture = pieces[Part.armFront.assetName]?.texture,
              let backTexture = pieces[Part.armBack.assetName]?.texture else { return false }
        torso.texture = dressTexture
        front.texture = frontTexture
        back.texture = backTexture
        currentOutfit = outfit
        return true
    }

    @MainActor
    static func makeOutfitPreview(_ pieces: [String: HeroOutfitCatalog.Piece]) -> UIImage? {
        let layers = partSpecs.compactMap { spec -> (UIImage, CGRect)? in
            let name = spec.part.assetName
            guard let image = pieces[name]?.image ?? UIImage(named: name) else { return nil }
            let frame = CGRect(
                x: 154 + spec.joint.x - spec.anchor.x * spec.size.width,
                y: 231 - spec.joint.y + spec.hipInset - (1 - spec.anchor.y) * spec.size.height,
                width: spec.size.width,
                height: spec.size.height
            )
            return (image, frame)
        }
        guard layers.count == partSpecs.count else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 260, height: 472), format: format).image { _ in
            for (image, frame) in layers { image.draw(in: frame) }
        }
    }

    private func buildParts() {
        for (index, spec) in Self.partSpecs.enumerated() {
            let name = spec.part.assetName
            let sprite: SKSpriteNode
            if let texture = Self.loadTextureIfPresent(named: name) {
                sprite = SKSpriteNode(texture: texture, size: spec.size)
            } else {
                sprite = SKSpriteNode(color: .clear, size: spec.size)
            }
            sprite.name = name
            sprite.zPosition = CGFloat(index + 1)
            sprite.anchorPoint = spec.anchor
            sprite.position = CGPoint(x: spec.joint.x, y: spec.joint.y - spec.hipInset)
            addChild(sprite)
            parts[spec.part] = sprite
        }
    }

    private static func setPose(
        of sprite: SKSpriteNode,
        spec: PartSpec,
        bodyAngle: CGFloat,
        bodyLift: CGFloat,
        swing: CGFloat,
        strength: CGFloat,
        moving: Bool
    ) {
        var joint = rotated(spec.joint, by: bodyAngle)
        joint.y += bodyLift
        var angle: CGFloat
        switch spec.part {
        case .hairBack:
            joint = spec.joint
            angle = moving ? (-0.09 + 0.03 * swing) * strength : 0.025 * swing
        case .torsoDress:
            angle = bodyAngle
        case .headFace:
            angle = 0.015 * swing * strength
        case .armFront, .armBack:
            let direction: CGFloat = spec.part == .armFront ? -1 : 1
            angle = bodyAngle + direction * (moving ? 0.28 : 0.03) * swing * strength
        case .legFront, .legBack:
            let direction: CGFloat = spec.part == .legFront ? 1 : -1
            let stride = moving ? direction * strideAngle * swing * strength : 0
            angle = bodyAngle + stride
            if !moving { joint = spec.joint }
            let fromHip = rotated(CGPoint(x: 0, y: -spec.hipInset), by: angle)
            joint.x += fromHip.x
            joint.y += fromHip.y
            let warp = heelWarp(for: stride)
            if sprite.warpGeometry !== warp { sprite.warpGeometry = warp }
        }
        sprite.position = joint
        sprite.zRotation = angle
    }

    private static func rotated(_ point: CGPoint, by radians: CGFloat) -> CGPoint {
        CGPoint(x: point.x * cos(radians) - point.y * sin(radians),
                y: point.x * sin(radians) + point.y * cos(radians))
    }

    static func heelWarp(for stride: CGFloat) -> SKWarpGeometryGrid? {
        let lift = min(1, max(0, (-stride / strideAngle - 0.45) / 0.55))
        return heelWarps[Int((lift * CGFloat(heelWarps.count - 1)).rounded())]
    }

    private static func makeHeelWarps() -> [SKWarpGeometryGrid?] {
        let grid = SKWarpGeometryGrid(columns: 2, rows: 12)
        let sources = (0..<grid.vertexCount).map { grid.sourcePosition(at: $0) }
        let forefoot = CGPoint(x: 72, y: 13)
        let steps = 12
        let bentGrids = (1...steps).map { level in
            let peakAngle = -.pi / 30 * CGFloat(level) / CGFloat(steps)
            let destinations = sources.map { vertex -> SIMD2<Float> in
                let x = CGFloat(vertex.x) * 90
                let y = CGFloat(vertex.y) * 140
                // Only the shoe and the area immediately above the ankle flex.
                let ankle = min(1, max(0, (48 - y) / 24))
                let angle = peakAngle * (1 - cos(.pi * ankle)) / 2
                let offset = rotated(CGPoint(x: x - forefoot.x, y: y - forefoot.y), by: angle)
                return SIMD2(Float((offset.x + forefoot.x) / 90),
                             Float((offset.y + forefoot.y) / 140))
            }
            return grid.replacingByDestinationPositions(positions: destinations)
        }
        return [nil] + bentGrids.map { Optional($0) }
    }

    private static func loadTextureIfPresent(named name: String) -> SKTexture? {
        #if canImport(UIKit)
        guard UIImage(named: name) != nil else { return nil }
        return SKTexture(imageNamed: name)
        #else
        return nil
        #endif
    }
}
