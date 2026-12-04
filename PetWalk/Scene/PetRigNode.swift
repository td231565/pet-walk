import Foundation
import SpriteKit
#if canImport(UIKit)
import UIKit
#endif

final class PetRigNode: SKNode {
    private struct StageFallbackDimensions {
        let body: CGSize
        let head: CGSize
        let leg: CGSize
        let tail: CGSize
    }

    static let defaultRigScale: CGFloat = 0.5
    private static let animationKey = "pet_rig_motion"

    private(set) var currentBreedId: String = "rabbit_mix"
    private(set) var currentStage: GrowthStage = .egg
    private(set) var currentMotionState: MotionState?

    private var hasBuiltChildren = false
    private var lastRequestedMotionState: MotionState?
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
        if hasBuiltChildren && currentBreedId == breedId && currentStage == stage {
            return
        }

        let preservedMotion = currentMotionState ?? lastRequestedMotionState

        removeAllActions()
        for child in children {
            child.removeAllActions()
            child.removeFromParent()
        }
        partsByName.removeAll()
        restOffsets.removeAll()

        currentBreedId = breedId
        currentStage = stage
        currentMotionState = nil

        switch stage {
        case .egg:
            let assetName = "pet_\(breedId)_egg"
            let egg = makeSpriteNode(named: assetName, fallbackSize: CGSize(width: 112, height: 136))
            egg.name = "egg"
            egg.zPosition = 1
            egg.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            let rest = CGPoint(x: 0, y: egg.size.height * 0.5)
            egg.position = rest
            addChild(egg)
            partsByName["egg"] = egg
            restOffsets["egg"] = rest

        case .juvenile, .youth, .prime, .final:
            let prefix = "pet_\(breedId)_\(stage.assetStageKey)"
            let fallback = Self.fallbackDimensions(for: stage)
            let legBack = makeSpriteNode(named: "\(prefix)_leg_back", fallbackSize: fallback.leg)
            let tail = makeSpriteNode(named: "\(prefix)_tail", fallbackSize: fallback.tail)
            let body = makeSpriteNode(named: "\(prefix)_body", fallbackSize: fallback.body)
            let legFront = makeSpriteNode(named: "\(prefix)_leg_front", fallbackSize: fallback.leg)
            let head = makeSpriteNode(named: "\(prefix)_head", fallbackSize: fallback.head)

            let bodyY = 0.72 * legFront.size.height + 0.36 * body.size.height

            configurePart(
                legBack,
                name: "leg_back",
                zPosition: 1,
                anchorPoint: CGPoint(x: 0.50, y: 0.85),
                position: CGPoint(x: 0.14 * body.size.width, y: 0.85 * legBack.size.height)
            )
            configurePart(
                tail,
                name: "tail",
                zPosition: 2,
                anchorPoint: CGPoint(x: 0.85, y: 0.50),
                position: CGPoint(x: -0.40 * body.size.width, y: bodyY - 0.14 * body.size.height)
            )
            configurePart(
                body,
                name: "body",
                zPosition: 3,
                anchorPoint: CGPoint(x: 0.50, y: 0.50),
                position: CGPoint(x: 0, y: bodyY)
            )
            configurePart(
                legFront,
                name: "leg_front",
                zPosition: 4,
                anchorPoint: CGPoint(x: 0.50, y: 0.85),
                position: CGPoint(x: -0.10 * body.size.width, y: 0.85 * legFront.size.height)
            )
            configurePart(
                head,
                name: "head",
                zPosition: 5,
                anchorPoint: CGPoint(x: 0.45, y: 0.20),
                position: CGPoint(x: 0.18 * body.size.width, y: bodyY + 0.28 * body.size.height)
            )
        }

        hasBuiltChildren = true

        if let preservedMotion {
            updateAnimation(for: preservedMotion)
        }
    }

    func updateAnimation(for state: MotionState) {
        lastRequestedMotionState = state
        guard currentMotionState != state else { return }
        currentMotionState = state
        resetPoseAndClearActions()

        if currentStage == .egg {
            applyEggAnimation(for: state)
        } else {
            applyArticulatedAnimation(for: state)
        }
    }

    private func configurePart(
        _ node: SKSpriteNode,
        name: String,
        zPosition: CGFloat,
        anchorPoint: CGPoint,
        position: CGPoint
    ) {
        node.name = name
        node.zPosition = zPosition
        node.anchorPoint = anchorPoint
        node.position = position
        addChild(node)
        partsByName[name] = node
        restOffsets[name] = position
    }

    private func resetPoseAndClearActions() {
        removeAllActions()
        for (name, node) in partsByName {
            node.removeAllActions()
            node.zRotation = 0
            if let rest = restOffsets[name] {
                node.position = rest
            }
        }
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

        case .walk:
            let roll = SKAction.repeatForever(.rotate(byAngle: -.pi * 2.0, duration: 1.35))
            let up = SKAction.moveBy(x: 0, y: 8.0, duration: 0.22)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -8.0, duration: 0.22)
            down.timingMode = .easeIn
            let bounce = SKAction.repeatForever(.sequence([up, down]))
            egg.run(roll, withKey: Self.animationKey)
            egg.run(bounce, withKey: "\(Self.animationKey)_bounce")

        case .run:
            let rollAction = SKAction.sequence([
                .wait(forDuration: 0),
                .repeatForever(.rotate(byAngle: -.pi * 2.0, duration: 1.35))
            ])
            rollAction.speed = 2.08

            let up = SKAction.moveBy(x: 0, y: 14.0, duration: 0.22)
            up.timingMode = .easeOut
            let down = SKAction.moveBy(x: 0, y: -14.0, duration: 0.22)
            down.timingMode = .easeIn
            let bounceAction = SKAction.sequence([
                .wait(forDuration: 0),
                .repeatForever(.sequence([up, down]))
            ])
            bounceAction.speed = 2.08

            egg.run(rollAction, withKey: Self.animationKey)
            egg.run(bounceAction, withKey: "\(Self.animationKey)_bounce")
        }
    }

    private func applyArticulatedAnimation(for state: MotionState) {
        switch state {
        case .idle:
            for key in ["body", "head", "tail"] {
                guard let node = partsByName[key] else { continue }
                let up = SKAction.moveBy(x: 0, y: 2.0, duration: 1.0)
                up.timingMode = .easeInEaseOut
                let down = SKAction.moveBy(x: 0, y: -2.0, duration: 1.0)
                down.timingMode = .easeInEaseOut
                node.run(.repeatForever(.sequence([up, down])), withKey: "\(Self.animationKey)_bob")
            }

            if let head = partsByName["head"] {
                let tiltA = SKAction.rotate(toAngle: 0.04, duration: 1.2, shortestUnitArc: true)
                tiltA.timingMode = .easeInEaseOut
                let tiltB = SKAction.rotate(toAngle: -0.03, duration: 1.2, shortestUnitArc: true)
                tiltB.timingMode = .easeInEaseOut
                head.run(.repeatForever(.sequence([tiltA, tiltB])), withKey: Self.animationKey)
            }

            applySymmetricSwing(
                node: partsByName["tail"],
                fromAngle: 0.12,
                toAngle: -0.12,
                halfDuration: 0.6
            )

        case .walk:
            let halfCycle: TimeInterval = 0.26
            let bounceHalf: TimeInterval = 0.13

            applySymmetricSwing(
                node: partsByName["leg_front"],
                fromAngle: 0.35,
                toAngle: -0.35,
                halfDuration: halfCycle
            )
            applySymmetricSwing(
                node: partsByName["leg_back"],
                fromAngle: -0.35,
                toAngle: 0.35,
                halfDuration: halfCycle
            )
            applySymmetricSwing(
                node: partsByName["tail"],
                fromAngle: 0.20,
                toAngle: -0.20,
                halfDuration: halfCycle
            )

            for key in ["body", "head", "tail"] {
                guard let node = partsByName[key] else { continue }
                let up = SKAction.moveBy(x: 0, y: 6.0, duration: bounceHalf)
                up.timingMode = .easeOut
                let down = SKAction.moveBy(x: 0, y: -6.0, duration: bounceHalf)
                down.timingMode = .easeIn
                node.run(.repeatForever(.sequence([up, down])), withKey: "\(Self.animationKey)_bob")
            }

        case .run:
            let baseHalfCycle: TimeInterval = 0.26
            let runActionSpeed: CGFloat = 1.625

            applySymmetricSwing(
                node: partsByName["leg_front"],
                fromAngle: 0.62,
                toAngle: -0.62,
                halfDuration: baseHalfCycle,
                actionSpeed: runActionSpeed
            )
            applySymmetricSwing(
                node: partsByName["leg_back"],
                fromAngle: -0.62,
                toAngle: 0.62,
                halfDuration: baseHalfCycle,
                actionSpeed: runActionSpeed
            )
            applySymmetricSwing(
                node: partsByName["tail"],
                fromAngle: 0.32,
                toAngle: -0.32,
                halfDuration: baseHalfCycle,
                actionSpeed: runActionSpeed
            )

            for key in ["body", "head", "tail"] {
                guard let node = partsByName[key] else { continue }
                let up = SKAction.moveBy(x: 0, y: 14.0, duration: baseHalfCycle)
                up.timingMode = .easeOut
                let down = SKAction.moveBy(x: 0, y: -14.0, duration: baseHalfCycle)
                down.timingMode = .easeIn
                let bounce = SKAction.sequence([
                    .wait(forDuration: 0),
                    .repeatForever(.sequence([up, down]))
                ])
                bounce.speed = runActionSpeed
                node.run(bounce, withKey: "\(Self.animationKey)_bob")
            }

            if let head = partsByName["head"] {
                head.zRotation = -0.06
            }
        }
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

    private static func fallbackDimensions(for stage: GrowthStage) -> StageFallbackDimensions {
        switch stage {
        case .egg, .juvenile:
            return StageFallbackDimensions(
                body: CGSize(width: 100, height: 110),
                head: CGSize(width: 96, height: 110),
                leg: CGSize(width: 48, height: 56),
                tail: CGSize(width: 36, height: 36)
            )
        case .youth:
            return StageFallbackDimensions(
                body: CGSize(width: 116, height: 126),
                head: CGSize(width: 108, height: 130),
                leg: CGSize(width: 54, height: 64),
                tail: CGSize(width: 42, height: 42)
            )
        case .prime:
            return StageFallbackDimensions(
                body: CGSize(width: 134, height: 144),
                head: CGSize(width: 120, height: 148),
                leg: CGSize(width: 62, height: 72),
                tail: CGSize(width: 48, height: 48)
            )
        case .final:
            return StageFallbackDimensions(
                body: CGSize(width: 150, height: 160),
                head: CGSize(width: 132, height: 168),
                leg: CGSize(width: 68, height: 80),
                tail: CGSize(width: 54, height: 54)
            )
        }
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
