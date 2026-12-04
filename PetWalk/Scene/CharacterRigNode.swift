import Foundation
import SpriteKit
#if canImport(UIKit)
import UIKit
#endif

final class CharacterRigNode: SKNode {
    static let defaultRigScale: CGFloat = 0.5
    static let shoeSoleOffsetUnscaled: CGFloat = -228.0

    private struct PartSpec {
        let name: String
        let zPosition: CGFloat
        let anchorPoint: CGPoint
        let restPosition: CGPoint
        let fallbackSize: CGSize
    }

    private static let partSpecs: [PartSpec] = [
        PartSpec(
            name: "hero_hair_back",
            zPosition: 1,
            anchorPoint: CGPoint(x: 0.65, y: 0.85),
            restPosition: CGPoint(x: 8, y: 175),
            fallbackSize: CGSize(width: 220, height: 300)
        ),
        PartSpec(
            name: "hero_leg_back",
            zPosition: 2,
            anchorPoint: CGPoint(x: 0.50, y: 0.90),
            restPosition: CGPoint(x: 12, y: -100),
            fallbackSize: CGSize(width: 90, height: 140)
        ),
        PartSpec(
            name: "hero_arm_back",
            zPosition: 3,
            anchorPoint: CGPoint(x: 0.50, y: 0.85),
            restPosition: CGPoint(x: 24, y: 50),
            fallbackSize: CGSize(width: 70, height: 150)
        ),
        PartSpec(
            name: "hero_torso_dress",
            zPosition: 4,
            anchorPoint: CGPoint(x: 0.50, y: 0.50),
            restPosition: CGPoint(x: 0, y: 0),
            fallbackSize: CGSize(width: 190, height: 230)
        ),
        PartSpec(
            name: "hero_leg_front",
            zPosition: 5,
            anchorPoint: CGPoint(x: 0.50, y: 0.90),
            restPosition: CGPoint(x: -8, y: -102),
            fallbackSize: CGSize(width: 90, height: 140)
        ),
        PartSpec(
            name: "hero_head_face",
            zPosition: 6,
            anchorPoint: CGPoint(x: 0.48, y: 0.15),
            restPosition: CGPoint(x: 4, y: 78),
            fallbackSize: CGSize(width: 180, height: 190)
        ),
        PartSpec(
            name: "hero_arm_front",
            zPosition: 7,
            anchorPoint: CGPoint(x: 0.50, y: 0.85),
            restPosition: CGPoint(x: -18, y: 52),
            fallbackSize: CGSize(width: 76, height: 160)
        )
    ]

    private static let animationKey = "character_rig_motion"

    private(set) var currentMotionState: MotionState?
    private var partsByName: [String: SKSpriteNode] = [:]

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
        resetPoseAndClearActions()

        switch state {
        case .idle:
            applyIdleAnimation()
        case .walk:
            applyWalkAnimation()
        case .run:
            applyRunAnimation()
        }
    }

    private func buildParts() {
        for spec in Self.partSpecs {
            let sprite = makeSpriteNode(named: spec.name, fallbackSize: spec.fallbackSize)
            sprite.name = spec.name
            sprite.zPosition = spec.zPosition
            sprite.anchorPoint = spec.anchorPoint
            sprite.position = spec.restPosition
            addChild(sprite)
            partsByName[spec.name] = sprite
        }
    }

    private func resetPoseAndClearActions() {
        removeAllActions()
        for spec in Self.partSpecs {
            guard let node = partsByName[spec.name] else { continue }
            node.removeAllActions()
            node.position = spec.restPosition
            node.zRotation = 0
        }
    }

    private func applyIdleAnimation() {
        if let torso = partsByName["hero_torso_dress"] {
            let up = SKAction.moveBy(x: 0, y: 2.0, duration: 1.1)
            up.timingMode = .easeInEaseOut
            let down = SKAction.moveBy(x: 0, y: -2.0, duration: 1.1)
            down.timingMode = .easeInEaseOut
            torso.run(.repeatForever(.sequence([up, down])), withKey: Self.animationKey)
        }

        if let head = partsByName["hero_head_face"] {
            let nodA = SKAction.rotate(toAngle: 0.025, duration: 1.4, shortestUnitArc: true)
            nodA.timingMode = .easeInEaseOut
            let nodB = SKAction.rotate(toAngle: -0.015, duration: 1.4, shortestUnitArc: true)
            nodB.timingMode = .easeInEaseOut
            head.run(.repeatForever(.sequence([nodA, nodB])), withKey: Self.animationKey)
        }

        if let hairBack = partsByName["hero_hair_back"] {
            let swayA = SKAction.rotate(toAngle: -0.035, duration: 1.5, shortestUnitArc: true)
            swayA.timingMode = .easeInEaseOut
            let swayB = SKAction.rotate(toAngle: 0.02, duration: 1.5, shortestUnitArc: true)
            swayB.timingMode = .easeInEaseOut
            hairBack.run(.repeatForever(.sequence([swayA, swayB])), withKey: Self.animationKey)
        }

        applySymmetricSwing(
            node: partsByName["hero_arm_front"],
            fromAngle: 0.03,
            toAngle: -0.03,
            halfDuration: 1.2
        )
        applySymmetricSwing(
            node: partsByName["hero_arm_back"],
            fromAngle: -0.03,
            toAngle: 0.03,
            halfDuration: 1.2
        )
    }

    private func applyWalkAnimation() {
        let halfCycle: TimeInterval = 0.32
        let bounceHalf: TimeInterval = 0.16

        applySymmetricSwing(
            node: partsByName["hero_leg_front"],
            fromAngle: 0.34,
            toAngle: -0.34,
            halfDuration: halfCycle
        )
        applySymmetricSwing(
            node: partsByName["hero_leg_back"],
            fromAngle: -0.34,
            toAngle: 0.34,
            halfDuration: halfCycle
        )
        applySymmetricSwing(
            node: partsByName["hero_arm_front"],
            fromAngle: -0.28,
            toAngle: 0.28,
            halfDuration: halfCycle
        )
        applySymmetricSwing(
            node: partsByName["hero_arm_back"],
            fromAngle: 0.28,
            toAngle: -0.28,
            halfDuration: halfCycle
        )

        if let torso = partsByName["hero_torso_dress"] {
            torso.zRotation = -0.03
            let up = SKAction.moveBy(x: 0, y: 4.0, duration: bounceHalf)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -4.0, duration: bounceHalf)
            down.timingMode = .easeIn
            torso.run(.repeatForever(.sequence([up, down])), withKey: Self.animationKey)
        }

        if let head = partsByName["hero_head_face"] {
            let up = SKAction.moveBy(x: 0, y: 2.0, duration: bounceHalf)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -2.0, duration: bounceHalf)
            down.timingMode = .easeIn
            let bounce = SKAction.repeatForever(.sequence([up, down]))

            let tiltA = SKAction.rotate(toAngle: 0.015, duration: halfCycle, shortestUnitArc: true)
            tiltA.timingMode = .easeInEaseOut
            let tiltB = SKAction.rotate(toAngle: -0.015, duration: halfCycle, shortestUnitArc: true)
            tiltB.timingMode = .easeInEaseOut
            let tilt = SKAction.repeatForever(.sequence([tiltA, tiltB]))

            head.run(.group([bounce, tilt]), withKey: Self.animationKey)
        }

        applySymmetricSwing(
            node: partsByName["hero_hair_back"],
            fromAngle: -0.06,
            toAngle: -0.12,
            halfDuration: halfCycle
        )
    }

    private func applyRunAnimation() {
        let baseHalfCycle: TimeInterval = 0.32
        let baseBounceHalf: TimeInterval = 0.16
        let runActionSpeed: CGFloat = 1.684

        applySymmetricSwing(
            node: partsByName["hero_leg_front"],
            fromAngle: 0.58,
            toAngle: -0.58,
            halfDuration: baseHalfCycle,
            actionSpeed: runActionSpeed
        )
        applySymmetricSwing(
            node: partsByName["hero_leg_back"],
            fromAngle: -0.58,
            toAngle: 0.58,
            halfDuration: baseHalfCycle,
            actionSpeed: runActionSpeed
        )
        applySymmetricSwing(
            node: partsByName["hero_arm_front"],
            fromAngle: -0.55,
            toAngle: 0.55,
            halfDuration: baseHalfCycle,
            actionSpeed: runActionSpeed
        )
        applySymmetricSwing(
            node: partsByName["hero_arm_back"],
            fromAngle: 0.55,
            toAngle: -0.55,
            halfDuration: baseHalfCycle,
            actionSpeed: runActionSpeed
        )

        if let torso = partsByName["hero_torso_dress"] {
            torso.zRotation = -0.09
            let up = SKAction.moveBy(x: 0, y: 7.0, duration: baseBounceHalf)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -7.0, duration: baseBounceHalf)
            down.timingMode = .easeIn
            let bounce = SKAction.sequence([
                .wait(forDuration: 0),
                .repeatForever(.sequence([up, down]))
            ])
            bounce.speed = runActionSpeed
            torso.run(bounce, withKey: Self.animationKey)
        }

        if let head = partsByName["hero_head_face"] {
            head.zRotation = 0.03
            let up = SKAction.moveBy(x: 0, y: 4.0, duration: baseBounceHalf)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -4.0, duration: baseBounceHalf)
            down.timingMode = .easeIn
            let bounce = SKAction.sequence([
                .wait(forDuration: 0),
                .repeatForever(.sequence([up, down]))
            ])
            bounce.speed = runActionSpeed
            head.run(bounce, withKey: Self.animationKey)
        }

        applySymmetricSwing(
            node: partsByName["hero_hair_back"],
            fromAngle: -0.16,
            toAngle: -0.26,
            halfDuration: baseHalfCycle,
            actionSpeed: runActionSpeed
        )
    }

    private func applySymmetricSwing(
        node: SKSpriteNode?,
        fromAngle: CGFloat,
        toAngle: CGFloat,
        halfDuration: TimeInterval,
        actionSpeed: CGFloat = 1.0
    ) {
        guard let node else { return }
        let start = SKAction.rotate(toAngle: fromAngle, duration: halfDuration * 0.5, shortestUnitArc: true)
        start.timingMode = .easeInEaseOut
        let swingA = SKAction.rotate(toAngle: toAngle, duration: halfDuration, shortestUnitArc: true)
        swingA.timingMode = .easeInEaseOut
        let swingB = SKAction.rotate(toAngle: fromAngle, duration: halfDuration, shortestUnitArc: true)
        swingB.timingMode = .easeInEaseOut
        let loop = SKAction.repeatForever(.sequence([swingA, swingB]))
        let action = SKAction.sequence([start, loop])
        action.speed = actionSpeed
        node.run(action, withKey: Self.animationKey)
    }

    private func makeSpriteNode(named name: String, fallbackSize: CGSize) -> SKSpriteNode {
        if let texture = Self.loadTextureIfPresent(named: name) {
            return SKSpriteNode(texture: texture)
        }
        return SKSpriteNode(color: .clear, size: fallbackSize)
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
