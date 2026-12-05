import Foundation
import ImageIO
import SpriteKit

final class PetRigNode: SKNode {
    private struct RabbitLayout: Decodable {
        let suggestedPixelsPerRigPoint: CGFloat
        let previewRotationDegrees: [String: CGFloat]
        let stages: [String: Stage]
    }

    private struct Stage: Decodable {
        let origin: [CGFloat]?
        let layers: [Layer]?
    }

    private struct Layer: Decodable {
        let part: String
        let file: String
        let z: CGFloat
        let rect: [CGFloat]
        let pivot: [CGFloat]
    }

    static let defaultRigScale: CGFloat = 0.5
    private static let animationKey = "pet_rig_motion"
    private static let spriteDirectory = "RabbitSprites"
    private static let rabbitLayout: RabbitLayout? = {
        guard let url = Bundle.main.url(forResource: "rig-layout", withExtension: "json", subdirectory: spriteDirectory),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RabbitLayout.self, from: data)
    }()

    private(set) var currentBreedId = "rabbit_mix"
    private(set) var currentStage: GrowthStage = .egg
    private(set) var currentMotionState: MotionState?

    private var partsByName: [String: SKSpriteNode] = [:]
    private var restOffsets: [String: CGPoint] = [:]

    override init() {
        super.init()
        setScale(Self.defaultRigScale)
        configure(breedId: "rabbit_mix", stage: .egg)
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        setScale(Self.defaultRigScale)
        configure(breedId: "rabbit_mix", stage: .egg)
    }

    func configure(breedId: String, stage: GrowthStage) {
        if !partsByName.isEmpty && currentBreedId == breedId && currentStage == stage { return }

        let preservedMotion = currentMotionState
        for part in partsByName.values { part.removeAllActions() }
        removeAllChildren()
        partsByName.removeAll()
        restOffsets.removeAll()
        currentBreedId = breedId
        currentStage = stage
        currentMotionState = nil

        if stage == .egg {
            // Anchor at the center for rolling; seat the visible shell above the path.
            addPart(name: "egg", asset: "pet_rabbit_mix_egg", z: 1,
                    size: CGSize(width: 112, height: 134), anchor: CGPoint(x: 0.5, y: 0.5),
                    rest: CGPoint(x: 0, y: 62.6))
        } else if let layout = Self.rabbitLayout,
                  let stageLayout = layout.stages[stage.assetStageKey],
                  let origin = stageLayout.origin, origin.count == 2,
                  let layers = stageLayout.layers {
            let pixelsPerPoint = layout.suggestedPixelsPerRigPoint
            for layer in layers where layer.rect.count == 4 && layer.pivot.count == 2 {
                let width = layer.rect[2]
                let height = layer.rect[3]
                let x = layer.pivot[0]
                let y = layer.pivot[1]
                addPart(name: layer.part, asset: (layer.file as NSString).deletingPathExtension, z: layer.z,
                        size: CGSize(width: width / pixelsPerPoint, height: height / pixelsPerPoint),
                        anchor: CGPoint(x: x / width, y: 1 - y / height),
                        rest: CGPoint(x: (layer.rect[0] + x - origin[0]) / pixelsPerPoint,
                                      y: (origin[1] - layer.rect[1] - y) / pixelsPerPoint))
            }
        }

        if let preservedMotion { updateAnimation(for: preservedMotion) }
    }

    func updateAnimation(for state: MotionState) {
        guard currentMotionState != state else { return }
        currentMotionState = state
        for (name, node) in partsByName {
            node.removeAllActions()
            node.zRotation = 0
            node.position = restOffsets[name] ?? .zero
        }

        if currentStage == .egg {
            applyEggAnimation(for: state)
        } else {
            applyArticulatedAnimation(for: state)
        }
    }

    private func addPart(name: String, asset: String, z: CGFloat, size: CGSize, anchor: CGPoint, rest: CGPoint) {
        let texture = currentBreedId == "rabbit_mix" ? Self.rabbitTexture(named: asset) : nil
        let sprite = SKSpriteNode(texture: texture, color: .clear, size: size)
        sprite.name = name
        sprite.anchorPoint = anchor
        sprite.zPosition = z
        sprite.position = rest
        addChild(sprite)
        partsByName[name] = sprite
        restOffsets[name] = rest
    }

    static func rabbitImage(named name: String) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: spriteDirectory),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static func rabbitTexture(named name: String) -> SKTexture? {
        rabbitImage(named: name).map { SKTexture(cgImage: $0) }
    }

    private func applyEggAnimation(for state: MotionState) {
        guard let egg = partsByName["egg"] else { return }

        switch state {
        case .idle:
            let rockA = SKAction.rotate(toAngle: 0.08, duration: 0.9, shortestUnitArc: true)
            rockA.timingMode = .easeInEaseOut
            let rockB = SKAction.rotate(toAngle: -0.08, duration: 0.9, shortestUnitArc: true)
            rockB.timingMode = .easeInEaseOut
            let rockLoop = SKAction.repeatForever(.sequence([rockA, rockB]))

            let up = SKAction.moveBy(x: 0, y: 1.5, duration: 0.9)
            up.timingMode = .easeInEaseOut
            let down = SKAction.moveBy(x: 0, y: -1.5, duration: 0.9)
            down.timingMode = .easeInEaseOut
            let breathLoop = SKAction.repeatForever(.sequence([up, down]))

            egg.run(.group([rockLoop, breathLoop]), withKey: Self.animationKey)

        case .moving:
            let roll = SKAction.repeatForever(.rotate(byAngle: -.pi * 2.0, duration: 1.35))
            let up = SKAction.moveBy(x: 0, y: 8.0, duration: 0.22)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -8.0, duration: 0.22)
            down.timingMode = .easeIn
            let bounce = SKAction.repeatForever(.sequence([up, down]))
            egg.run(roll, withKey: Self.animationKey)
            egg.run(bounce, withKey: "\(Self.animationKey)_bounce")
        }
    }

    private func applyArticulatedAnimation(for state: MotionState) {
        let duration: TimeInterval = state == .moving ? 0.56 : 2.2
        for (part, node) in partsByName {
            guard let rest = restOffsets[part] else { continue }
            let cycle = SKAction.customAction(withDuration: duration) { sprite, elapsed in
                Self.applyPose(to: sprite, part: part, rest: rest, state: state, cycle: elapsed / duration)
            }
            node.run(.repeatForever(cycle), withKey: Self.animationKey)
        }
    }

    // Use a common clock and lift for the moving parts so that they stay joined.
    // During idle, keep the feet planted while the chest breathes gently.
    private static func applyPose(to node: SKNode, part: String, rest: CGPoint, state: MotionState, cycle: CGFloat) {
        let phase = 2 * CGFloat.pi * cycle
        let stride = sin(phase)
        let lift = (1 - cos(phase)) / 2
        let degrees = rabbitLayout?.previewRotationDegrees[part] ?? 0
        let isFoot = part == "leg_front" || part == "leg_back"
        switch state {
        case .moving:
            let direction: CGFloat = part == "leg_back" || part == "tail" ? -1 : 1
            node.position = CGPoint(x: rest.x, y: rest.y + 5 * lift)
            node.zRotation = direction * degrees * .pi / 180 * stride
        case .idle:
            node.position = CGPoint(x: rest.x, y: rest.y + (isFoot ? 0 : lift))
            node.zRotation = isFoot ? 0 : degrees * .pi / 180 * stride / 3
        }
    }

    // Samples the same pose function used by SpriteKit actions for deterministic rendering checks.
    func setArticulatedPose(for state: MotionState, cycle: CGFloat) {
        guard currentStage != .egg else { return }
        for (part, node) in partsByName {
            guard let rest = restOffsets[part] else { continue }
            Self.applyPose(to: node, part: part, rest: rest, state: state, cycle: cycle)
        }
    }
}
