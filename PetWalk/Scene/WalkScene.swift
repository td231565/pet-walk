import Foundation
import SpriteKit
#if canImport(UIKit)
import UIKit
#endif

final class WalkScene: SKScene {
    static let rigScale: CGFloat = 0.5
    static let walkScrollSpeed: CGFloat = 70.0

    private static let maxFrameDeltaTime: TimeInterval = 1.0 / 15.0
    private static let pathHeightFraction: CGFloat = 0.20
    private static let foregroundSpacingFraction: CGFloat = 0.60
    private static let foregroundSpeedMultiplier: CGFloat = 0.50

    private struct Scenery: Equatable {
        let background: String
        let foreground: String
        let crops: [CGRect]
        let propScale: CGFloat

        // Crop boxes in each 2172 × 724 sheet, measured from the top left.
        static let forest = Scenery(
            background: "bg_forest_default",
            foreground: "fg_forest_shared",
            crops: [
                CGRect(x: 49, y: 265, width: 373, height: 287),
                CGRect(x: 444, y: 265, width: 478, height: 287),
                CGRect(x: 934, y: 265, width: 346, height: 287),
                CGRect(x: 1315, y: 265, width: 423, height: 287)
            ],
            propScale: 0.19
        )

        static let christmas = Scenery(
            background: "bg_christmas_woodland",
            foreground: "fg_christmas_snow",
            crops: [
                CGRect(x: 48, y: 210, width: 666, height: 400),
                CGRect(x: 778, y: 130, width: 520, height: 480),
                CGRect(x: 1382, y: 264, width: 751, height: 346)
            ],
            propScale: 0.105
        )
    }

    private let backgroundNode = SKSpriteNode()
    private let foregroundNode = SKNode()
    private let heroShadowNode = SKShapeNode()
    private let petShadowNode = SKShapeNode()
    private let petSlot1Node = PetRigNode()
    private let heroNode = CharacterRigNode()
    private let petSlot2AnchorNode = SKNode()

    private var scenery: Scenery?
    private var currentMotionState: MotionState = .idle
    private var lastUpdateTime: TimeInterval?
    private var hasBuiltBaseNodes = false

    override init(size: CGSize) {
        super.init(size: size)
        commonInit()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        commonInit()
    }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        layoutScene()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard hasBuiltBaseNodes else { return }
        layoutScene()
    }

    override func update(_ currentTime: TimeInterval) {
        guard currentTime.isFinite else { return }

        guard let previousTime = lastUpdateTime else {
            lastUpdateTime = currentTime
            return
        }

        let rawDt = currentTime - previousTime
        lastUpdateTime = currentTime

        guard rawDt > 0 else { return }

        let dt = min(rawDt, Self.maxFrameDeltaTime)
        let speed = scrollSpeed(for: currentMotionState)
        guard speed > 0 else { return }

        scrollForeground(distance: speed * Self.foregroundSpeedMultiplier * CGFloat(dt), width: sanitizedSceneSize().width)
    }

    func update(motionState: MotionState, holidayTheme: HolidayTheme?, activePet: PetRecord?) {
        currentMotionState = motionState

        heroNode.updateAnimation(for: motionState)

        if let pet = activePet {
            petSlot1Node.isHidden = false
            petShadowNode.isHidden = false
            petSlot1Node.configure(breedId: pet.breedId, stage: pet.growthStage)
            petSlot1Node.updateAnimation(for: motionState)
        } else {
            petSlot1Node.isHidden = true
            petShadowNode.isHidden = true
        }

        selectScenery(for: holidayTheme)
    }

    @MainActor
    func applyOutfit(_ outfit: HeroOutfit) -> Bool {
        heroNode.applyOutfit(outfit, catalog: .shared)
    }

    private func commonInit() {
        scaleMode = .resizeFill
        buildBaseNodes()
        hasBuiltBaseNodes = true
        selectScenery(for: nil)
        layoutScene()
    }

    private func buildBaseNodes() {
        backgroundNode.zPosition = 1
        backgroundNode.anchorPoint = CGPoint(x: 0.5, y: Self.pathHeightFraction)
        backgroundNode.color = SKColor(red: 0.44, green: 0.72, blue: 0.88, alpha: 1)
        addChild(backgroundNode)

        foregroundNode.name = "scene_foreground"
        foregroundNode.zPosition = 50
        addChild(foregroundNode)

        petShadowNode.name = "pet_shadow"
        petShadowNode.zPosition = 30
        petShadowNode.fillColor = .black
        petShadowNode.strokeColor = .clear
        petShadowNode.alpha = 0.14
        addChild(petShadowNode)

        heroShadowNode.name = "hero_shadow"
        heroShadowNode.zPosition = 30
        heroShadowNode.fillColor = .black
        heroShadowNode.strokeColor = .clear
        heroShadowNode.alpha = 0.14
        addChild(heroShadowNode)

        petSlot1Node.name = "pet_slot_1"
        petSlot1Node.zPosition = 35
        addChild(petSlot1Node)

        heroNode.name = "hero"
        heroNode.zPosition = 40
        addChild(heroNode)

        petSlot2AnchorNode.name = "pet_slot_2_anchor"
        petSlot2AnchorNode.zPosition = 45
        addChild(petSlot2AnchorNode)
    }

    private func selectScenery(for theme: HolidayTheme?) {
        let selected: Scenery = theme?.id == HolidayTheme.christmas.id ? .christmas : .forest
        guard selected != scenery else { return }

        scenery = selected
        backgroundNode.name = selected.background
        backgroundNode.texture = Self.loadTextureIfPresent(named: selected.background)

        foregroundNode.removeAllChildren()
        if let sheet = Self.loadTextureIfPresent(named: selected.foreground) {
            let size = sheet.size()
            for (index, crop) in selected.crops.enumerated() {
                let rect = CGRect(
                    x: crop.minX / size.width,
                    y: 1 - crop.maxY / size.height,
                    width: crop.width / size.width,
                    height: crop.height / size.height
                )
                let prop = SKSpriteNode(texture: SKTexture(rect: rect, in: sheet), size: crop.size)
                prop.name = "\(selected.foreground)_\(index)"
                prop.anchorPoint = CGPoint(x: 0.5, y: 0)
                foregroundNode.addChild(prop)
            }
        }
        let size = sanitizedSceneSize()
        layoutScenery(in: size, scale: responsiveScale(for: size))
    }

    private func responsiveScale(for size: CGSize) -> CGFloat {
        max(0.0001, min(1, size.width / 375, size.height / 720))
    }

    private func layoutScenery(in size: CGSize, scale: CGFloat) {
        let artwork = backgroundNode.texture?.size() ?? size
        let cover = max(size.width / artwork.width, size.height / artwork.height)
        backgroundNode.size = CGSize(width: artwork.width * cover, height: artwork.height * cover)
        backgroundNode.position = CGPoint(x: size.width * 0.5, y: size.height * Self.pathHeightFraction)

        guard let scenery else { return }
        for (index, prop) in foregroundNode.children.enumerated() {
            prop.setScale(scale * scenery.propScale)
            prop.position = CGPoint(
                x: size.width * (0.16 + CGFloat(index) * Self.foregroundSpacingFraction),
                y: size.height * 0.055
            )
        }
    }

    private func layoutScene() {
        let effectiveSize = sanitizedSceneSize()
        let responsiveScale = responsiveScale(for: effectiveSize)
        let appliedRigScale = Self.rigScale * responsiveScale
        let pathY = effectiveSize.height * Self.pathHeightFraction
        layoutScenery(in: effectiveSize, scale: responsiveScale)

        heroNode.setScale(appliedRigScale)
        heroNode.position = CGPoint(
            x: effectiveSize.width * 0.60,
            y: pathY - CharacterRigNode.shoeSoleOffsetUnscaled * appliedRigScale
        )

        heroShadowNode.path = CGPath(
            ellipseIn: CGRect(
                x: -31.0 * responsiveScale,
                y: -7.0 * responsiveScale,
                width: 62.0 * responsiveScale,
                height: 14.0 * responsiveScale
            ),
            transform: nil
        )
        heroShadowNode.position = CGPoint(x: heroNode.position.x, y: pathY - 2.0)

        petSlot1Node.setScale(appliedRigScale)
        petSlot1Node.position = CGPoint(x: effectiveSize.width * 0.165, y: pathY)

        petShadowNode.path = CGPath(
            ellipseIn: CGRect(
                x: -20.0 * responsiveScale,
                y: -5.0 * responsiveScale,
                width: 40.0 * responsiveScale,
                height: 10.0 * responsiveScale
            ),
            transform: nil
        )
        petShadowNode.position = CGPoint(x: petSlot1Node.position.x, y: pathY - 2.0)

        petSlot2AnchorNode.position = CGPoint(
            x: effectiveSize.width * 0.26,
            y: effectiveSize.height * 0.56
        )
    }

    private func scrollForeground(distance: CGFloat, width: CGFloat) {
        let spacing = width * Self.foregroundSpacingFraction
        let props = foregroundNode.children
        let span = spacing * CGFloat(props.count)
        for prop in props {
            prop.position.x -= distance
            while prop.position.x + prop.frame.width * 0.5 <= 0 {
                prop.position.x += span
            }
        }
    }

    private func scrollSpeed(for state: MotionState) -> CGFloat {
        switch state {
        case .idle:
            return 0.0
        case .moving:
            return Self.walkScrollSpeed
        }
    }

    private func sanitizedSceneSize() -> CGSize {
        let w = size.width.isFinite ? max(size.width, 1.0) : 1.0
        let h = size.height.isFinite ? max(size.height, 1.0) : 1.0
        return CGSize(width: w, height: h)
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
