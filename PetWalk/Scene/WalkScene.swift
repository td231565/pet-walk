import Foundation
import CoreImage.CIFilterBuiltins
import SpriteKit
#if canImport(UIKit)
import UIKit
#endif

final class WalkScene: SKScene {
    static let rigScale: CGFloat = 0.5
    static let walkScrollSpeed: CGFloat = 70.0
    static let runScrollSpeed: CGFloat = 165.0

    private static let farParallaxMultiplier: CGFloat = 0.20
    private static let midParallaxMultiplier: CGFloat = 0.55
    private static let foreParallaxMultiplier: CGFloat = 1.00
    private static let maxFrameDeltaTime: TimeInterval = 1.0 / 15.0
    private static let pathHeightFraction: CGFloat = 0.20
    private static let foregroundSpacingFraction: CGFloat = 0.60
    private static let foregroundSpeedMultiplier: CGFloat = 0.50

    // Crop boxes in the 2172 × 724 transparent sheet, measured from the top left.
    private static let forestForegroundCrops = [
        CGRect(x: 49, y: 265, width: 373, height: 287),
        CGRect(x: 444, y: 265, width: 478, height: 287),
        CGRect(x: 934, y: 265, width: 346, height: 287),
        CGRect(x: 1315, y: 265, width: 423, height: 287),
        CGRect(x: 1760, y: 265, width: 355, height: 287)
    ]
    private static let imageContext = CIContext()
    private static let backgroundTextures = [
        "bg_mid": saturatedTexture(named: "bg_mid", saturation: 1.20),
        "bg_fore": saturatedTexture(named: "bg_fore", saturation: 1.12)
    ].compactMapValues { $0 }
    private static let clearSkyTop = SKColor(red: 0.44, green: 0.72, blue: 0.88, alpha: 1)
    private static let clearSkyTexture = makeVerticalGradientTexture(
        topColor: clearSkyTop,
        bottomColor: SKColor(red: 0.80, green: 0.91, blue: 0.95, alpha: 1)
    )

    private struct ParallaxLayer {
        let container: SKNode
        let tiles: [SKSpriteNode]
        let multiplier: CGFloat
        var tileWidth: CGFloat
    }

    private let skyGradientNode = SKSpriteNode()
    private let defaultForestNode = SKSpriteNode()
    private let forestForegroundNode = SKNode()
    private let bgFarContainer = SKNode()
    private let bgMidContainer = SKNode()
    private let bgForeContainer = SKNode()
    private let heroShadowNode = SKShapeNode()
    private let petShadowNode = SKShapeNode()
    private let petSlot1Node = PetRigNode()
    private let heroNode = CharacterRigNode()
    private let petSlot2AnchorNode = SKNode()

    private var farLayer: ParallaxLayer?
    private var midLayer: ParallaxLayer?
    private var foreLayer: ParallaxLayer?

    private var holidaySnowFarNode: SKEmitterNode?
    private var holidaySnowNearNode: SKEmitterNode?
    private var holidayProps: [SKSpriteNode] = []
    private var fallbackParticleTexture: SKTexture?

    private var currentMotionState: MotionState = .idle
    private var currentHolidayTheme: HolidayTheme?
    private var lastUpdateTime: TimeInterval?
    private var lastAppliedRigScale: CGFloat = WalkScene.rigScale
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

        let effectiveWidth = max(size.width, 1.0)
        if !defaultForestNode.isHidden {
            scrollForestForeground(distance: speed * Self.foregroundSpeedMultiplier * CGFloat(dt), width: effectiveWidth)
            return
        }
        scrollParallaxLayer(&farLayer, speed: speed, dt: dt)
        scrollParallaxLayer(&midLayer, speed: speed, dt: dt)
        scrollParallaxLayer(&foreLayer, speed: speed, dt: dt)

        scrollHolidayProps(speed: speed, dt: dt, effectiveWidth: effectiveWidth)
    }

    func update(motionState: MotionState, holidayTheme: HolidayTheme?, activePet: PetRecord?) {
        currentMotionState = motionState
        currentHolidayTheme = holidayTheme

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

        selectBackground(for: holidayTheme)
        applyHolidayOverlay(theme: holidayTheme, motionState: motionState)
    }

    private func commonInit() {
        scaleMode = .resizeFill
        buildBaseNodes()
        hasBuiltBaseNodes = true
        layoutScene()
        selectBackground(for: currentHolidayTheme)
    }

    private func buildBaseNodes() {
        skyGradientNode.name = "sky_gradient"
        skyGradientNode.zPosition = 0
        skyGradientNode.anchorPoint = CGPoint(x: 0, y: 0)
        skyGradientNode.position = .zero
        skyGradientNode.texture = Self.clearSkyTexture
        skyGradientNode.color = Self.clearSkyTexture == nil ? Self.clearSkyTop : .white
        addChild(skyGradientNode)

        defaultForestNode.name = "bg_forest_default"
        defaultForestNode.zPosition = 1
        defaultForestNode.anchorPoint = CGPoint(x: 0.5, y: Self.pathHeightFraction)
        defaultForestNode.texture = Self.loadTextureIfPresent(named: "bg_forest_default")
        addChild(defaultForestNode)

        buildForestForeground()

        farLayer = buildParallaxLayer(
            container: bgFarContainer,
            name: "bg_far",
            zPosition: 10,
            assetName: "bg_far",
            fallbackSize: CGSize(width: 1024, height: 512),
            multiplier: Self.farParallaxMultiplier
        )
        midLayer = buildParallaxLayer(
            container: bgMidContainer,
            name: "bg_mid",
            zPosition: 20,
            assetName: "bg_mid",
            fallbackSize: CGSize(width: 1024, height: 512),
            multiplier: Self.midParallaxMultiplier
        )
        foreLayer = buildParallaxLayer(
            container: bgForeContainer,
            name: "bg_fore",
            zPosition: 25,
            assetName: "bg_fore",
            fallbackSize: CGSize(width: 1024, height: 320),
            multiplier: Self.foreParallaxMultiplier
        )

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

    private func buildForestForeground() {
        forestForegroundNode.name = "fg_forest_shared"
        forestForegroundNode.zPosition = 50
        addChild(forestForegroundNode)
        guard let sheet = Self.loadTextureIfPresent(named: "fg_forest_shared") else { return }
        let sheetSize = sheet.size()
        for (index, crop) in Self.forestForegroundCrops.enumerated() {
            let rect = CGRect(
                x: crop.minX / sheetSize.width,
                y: 1 - crop.maxY / sheetSize.height,
                width: crop.width / sheetSize.width,
                height: crop.height / sheetSize.height
            )
            let sprite = SKSpriteNode(texture: SKTexture(rect: rect, in: sheet), size: crop.size)
            sprite.name = "fg_forest_shared_\(index)"
            sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
            forestForegroundNode.addChild(sprite)
        }
    }

    private func buildParallaxLayer(
        container: SKNode,
        name: String,
        zPosition: CGFloat,
        assetName: String,
        fallbackSize: CGSize,
        multiplier: CGFloat
    ) -> ParallaxLayer {
        container.name = name
        container.zPosition = zPosition
        addChild(container)

        var tiles: [SKSpriteNode] = []
        for index in 0..<2 {
            let tile = Self.backgroundTextures[assetName].map { SKSpriteNode(texture: $0) }
                ?? makeSpriteNode(named: assetName, fallbackSize: fallbackSize)
            tile.name = "\(name)_tile_\(index)"
            tile.anchorPoint = CGPoint(x: 0, y: 0)
            tile.position = .zero
            container.addChild(tile)
            tiles.append(tile)
        }

        return ParallaxLayer(
            container: container,
            tiles: tiles,
            multiplier: multiplier,
            tileWidth: fallbackSize.width
        )
    }

    private func layoutScene() {
        let effectiveSize = sanitizedSceneSize()
        let responsiveScale = max(
            0.0001,
            min(1.0, min(effectiveSize.width / 375.0, effectiveSize.height / 720.0))
        )
        let appliedRigScale = Self.rigScale * responsiveScale
        lastAppliedRigScale = appliedRigScale

        skyGradientNode.size = effectiveSize
        skyGradientNode.position = .zero

        let pathY = effectiveSize.height * Self.pathHeightFraction

        if let texture = defaultForestNode.texture {
            let artwork = texture.size()
            let scale = max(effectiveSize.width / artwork.width, effectiveSize.height / artwork.height)
            defaultForestNode.size = CGSize(width: artwork.width * scale, height: artwork.height * scale)
            defaultForestNode.position = CGPoint(x: effectiveSize.width * 0.5, y: pathY)
        }

        for (index, sprite) in forestForegroundNode.children.enumerated() {
            sprite.setScale(responsiveScale * 0.19)
            sprite.position = CGPoint(
                x: effectiveSize.width * (0.16 + CGFloat(index) * Self.foregroundSpacingFraction),
                y: effectiveSize.height * 0.055
            )
        }

        layoutParallaxLayer(
            &farLayer,
            y: effectiveSize.height * 0.22,
            tileHeight: effectiveSize.height * 0.56,
            aspectRatio: 2.0,
            effectiveWidth: effectiveSize.width
        )
        layoutParallaxLayer(
            &midLayer,
            y: effectiveSize.height * 0.16,
            tileHeight: effectiveSize.height * 0.54,
            aspectRatio: 2.0,
            effectiveWidth: effectiveSize.width
        )
        layoutParallaxLayer(
            &foreLayer,
            y: 0.0,
            tileHeight: effectiveSize.height * 0.32,
            aspectRatio: 3.2,
            effectiveWidth: effectiveSize.width
        )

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

        layoutHolidayNodesIfPresent(
            effectiveSize: effectiveSize,
            midTileWidth: midLayer?.tileWidth ?? effectiveSize.width,
            appliedRigScale: appliedRigScale
        )
    }

    private func layoutParallaxLayer(
        _ layer: inout ParallaxLayer?,
        y: CGFloat,
        tileHeight: CGFloat,
        aspectRatio: CGFloat,
        effectiveWidth: CGFloat
    ) {
        guard var current = layer else { return }

        let safeHeight = max(tileHeight, 1.0)
        let tileWidth = max(safeHeight * aspectRatio, effectiveWidth + 4.0)

        current.container.position = CGPoint(x: 0, y: y)
        current.tileWidth = tileWidth

        let tileSize = CGSize(width: tileWidth, height: safeHeight)
        if current.tiles.count == 2 {
            current.tiles[0].size = tileSize
            current.tiles[1].size = tileSize
            current.tiles[0].position = CGPoint(x: 0, y: 0)
            current.tiles[1].position = CGPoint(x: tileWidth, y: 0)
        }

        layer = current
    }

    private func scrollParallaxLayer(_ layer: inout ParallaxLayer?, speed: CGFloat, dt: TimeInterval) {
        guard let current = layer else { return }
        let tileWidth = current.tileWidth
        guard tileWidth > 0 else { return }

        let dx = speed * current.multiplier * CGFloat(dt)
        for tile in current.tiles {
            tile.position.x -= dx
            while tile.position.x <= -tileWidth {
                tile.position.x += tileWidth * 2.0
            }
        }
    }

    private func scrollForestForeground(distance: CGFloat, width: CGFloat) {
        let children = forestForegroundNode.children
        let span = width * Self.foregroundSpacingFraction * CGFloat(children.count)
        for sprite in children {
            sprite.position.x -= distance
            let leftEdge = -sprite.frame.width * 0.5
            while sprite.position.x <= leftEdge {
                sprite.position.x += span
            }
        }
    }

    private func scrollHolidayProps(speed: CGFloat, dt: TimeInterval, effectiveWidth: CGFloat) {
        let midSpan = max(effectiveWidth, midLayer?.tileWidth ?? effectiveWidth)
        let dx = speed * Self.midParallaxMultiplier * CGFloat(dt)

        for prop in holidayProps {
            let wrapLeft = -prop.frame.width * 0.5
            prop.position.x -= dx
            while prop.position.x <= wrapLeft {
                prop.position.x += midSpan
            }
        }
    }

    private func scrollSpeed(for state: MotionState) -> CGFloat {
        switch state {
        case .idle:
            return 0.0
        case .walk:
            return Self.walkScrollSpeed
        case .run:
            return Self.runScrollSpeed
        }
    }

    private func selectBackground(for theme: HolidayTheme?) {
        let showsDefaultForest = theme?.id != "christmas" && defaultForestNode.texture != nil
        defaultForestNode.isHidden = !showsDefaultForest
        forestForegroundNode.isHidden = !showsDefaultForest
        skyGradientNode.isHidden = showsDefaultForest
        bgFarContainer.isHidden = showsDefaultForest
        bgMidContainer.isHidden = showsDefaultForest
        bgForeContainer.isHidden = showsDefaultForest
    }

    private func applyHolidayOverlay(theme: HolidayTheme?, motionState: MotionState) {
        guard let theme, theme.id == "christmas" else {
            removeHolidayOverlay()
            return
        }

        ensureHolidayOverlayNodes(theme: theme, effectiveSize: sanitizedSceneSize())

        // Layer B: Dual-layer snow wind coupling
        if let settings = theme.particleSettings {
            let windX: CGFloat
            switch motionState {
            case .idle:
                windX = CGFloat(settings.idleWindX)
            case .walk:
                windX = CGFloat(settings.walkWindX)
            case .run:
                windX = CGFloat(settings.runWindX)
            }
            holidaySnowFarNode?.xAcceleration = windX
            holidaySnowNearNode?.xAcceleration = windX
        }
    }

    private func ensureHolidayOverlayNodes(theme: HolidayTheme, effectiveSize: CGSize) {
        // Layer B: Snow emitters
        if let settings = theme.particleSettings {
            let textureName = theme.particleTextureName ?? "holiday_christmas_particle"
            let particleTexture = Self.loadTextureIfPresent(named: textureName) ?? getOrCreateFallbackParticleTexture()

            if holidaySnowFarNode == nil {
                let far = makeSnowEmitter(
                    name: "holiday_snow_far",
                    zPosition: 15,
                    texture: particleTexture,
                    birthRate: settings.farBirthRate,
                    fallSpeed: settings.farFallSpeed,
                    scale: settings.farScale,
                    alpha: settings.farAlpha,
                    effectiveSize: effectiveSize
                )
                addChild(far)
                holidaySnowFarNode = far
            }

            if holidaySnowNearNode == nil {
                let near = makeSnowEmitter(
                    name: "holiday_snow_near",
                    zPosition: 60,
                    texture: particleTexture,
                    birthRate: settings.nearBirthRate,
                    fallSpeed: settings.nearFallSpeed,
                    scale: settings.nearScale,
                    alpha: settings.nearAlpha,
                    effectiveSize: effectiveSize
                )
                addChild(near)
                holidaySnowNearNode = near
            }
        }

        guard holidayProps.isEmpty,
              let shrubName = theme.propTextureNames.first,
              let shrubTexture = Self.loadTextureIfPresent(named: shrubName) else { return }

        for index in 1...3 {
            let shrub = SKSpriteNode(texture: shrubTexture)
            shrub.name = "holiday_prop_\(index)"
            shrub.zPosition = 22
            shrub.anchorPoint = CGPoint(x: 0.5, y: 0)
            addChild(shrub)
            holidayProps.append(shrub)
        }
        layoutHolidayProps(in: effectiveSize, midTileWidth: midLayer?.tileWidth ?? effectiveSize.width, scale: lastAppliedRigScale)
    }

    private func layoutHolidayNodesIfPresent(
        effectiveSize: CGSize,
        midTileWidth: CGFloat,
        appliedRigScale: CGFloat
    ) {
        if let settings = currentHolidayTheme?.particleSettings {
            if let far = holidaySnowFarNode {
                layoutSnowEmitter(far, fallSpeed: settings.farFallSpeed, effectiveSize: effectiveSize)
            }
            if let near = holidaySnowNearNode {
                layoutSnowEmitter(near, fallSpeed: settings.nearFallSpeed, effectiveSize: effectiveSize)
            }
        }

        layoutHolidayProps(in: effectiveSize, midTileWidth: midTileWidth, scale: appliedRigScale)
    }

    private func layoutHolidayProps(in size: CGSize, midTileWidth: CGFloat, scale: CGFloat) {
        guard !holidayProps.isEmpty else { return }
        let spacing = max(size.width, midTileWidth) / CGFloat(holidayProps.count)
        for (index, prop) in holidayProps.enumerated() {
            prop.setScale(scale * 1.12)
            prop.position = CGPoint(x: size.width * 0.35 + CGFloat(index) * spacing, y: size.height * 0.262)
        }
    }

    private func removeHolidayOverlay() {
        holidaySnowFarNode?.removeAllActions()
        holidaySnowFarNode?.removeFromParent()
        holidaySnowFarNode = nil

        holidaySnowNearNode?.removeAllActions()
        holidaySnowNearNode?.removeFromParent()
        holidaySnowNearNode = nil

        for prop in holidayProps { prop.removeFromParent() }
        holidayProps.removeAll()
    }

    private func makeSnowEmitter(
        name: String,
        zPosition: CGFloat,
        texture: SKTexture,
        birthRate: Double,
        fallSpeed: Double,
        scale: Double,
        alpha: Double,
        effectiveSize: CGSize
    ) -> SKEmitterNode {
        let emitter = SKEmitterNode()
        emitter.name = name
        emitter.zPosition = zPosition
        emitter.particleTexture = texture
        emitter.particleBirthRate = CGFloat(birthRate)
        emitter.particleSpeed = CGFloat(fallSpeed)
        emitter.particleSpeedRange = CGFloat(fallSpeed * 0.25)
        emitter.particleScale = CGFloat(scale)
        emitter.particleScaleRange = CGFloat(scale * 0.20)
        emitter.particleAlpha = CGFloat(alpha)
        emitter.particleAlphaRange = 0.15
        emitter.emissionAngle = -.pi * 0.5
        emitter.emissionAngleRange = 0.25
        emitter.yAcceleration = -8.0
        emitter.targetNode = self
        layoutSnowEmitter(emitter, fallSpeed: fallSpeed, effectiveSize: effectiveSize)
        return emitter
    }

    private func layoutSnowEmitter(
        _ emitter: SKEmitterNode,
        fallSpeed: Double,
        effectiveSize: CGSize
    ) {
        emitter.particleLifetime = max(4.0, effectiveSize.height / max(CGFloat(fallSpeed), 10.0) + 2.0)
        emitter.particlePosition = CGPoint(x: effectiveSize.width * 0.5, y: effectiveSize.height + 16.0)
        emitter.particlePositionRange = CGVector(dx: effectiveSize.width * 1.4, dy: 0)
    }

    private func sanitizedSceneSize() -> CGSize {
        let w = size.width.isFinite ? max(size.width, 1.0) : 1.0
        let h = size.height.isFinite ? max(size.height, 1.0) : 1.0
        return CGSize(width: w, height: h)
    }

    private func getOrCreateFallbackParticleTexture() -> SKTexture {
        if let existing = fallbackParticleTexture {
            return existing
        }
        let created = Self.makeFallbackCircleTexture(diameter: 16)
        fallbackParticleTexture = created
        return created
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

    private static func saturatedTexture(named name: String, saturation: Float) -> SKTexture? {
        #if canImport(UIKit)
        guard let source = UIImage(named: name)?.cgImage else { return nil }
        let image = CIImage(cgImage: source)
        let filter = CIFilter.colorControls()
        filter.inputImage = image
        filter.saturation = saturation
        guard let output = filter.outputImage,
              let pixels = imageContext.createCGImage(output, from: image.extent) else { return nil }
        return SKTexture(cgImage: pixels)
        #else
        return nil
        #endif
    }

    private static func makeVerticalGradientTexture(topColor: SKColor, bottomColor: SKColor) -> SKTexture? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let height = 512
        guard let context = CGContext(
            data: nil,
            width: 2,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [bottomColor.cgColor, topColor.cgColor] as CFArray,
            locations: [0, 1]
        ) else { return nil }

        context.drawLinearGradient(
            gradient,
            start: .zero,
            end: CGPoint(x: 0, y: height),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        guard let image = context.makeImage() else { return nil }
        return SKTexture(cgImage: image)
    }

    private static func makeFallbackCircleTexture(diameter: Int) -> SKTexture {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: diameter,
            height: diameter,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return SKTexture()
        }

        let rect = CGRect(x: 1, y: 1, width: diameter - 2, height: diameter - 2)
        context.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        context.fillEllipse(in: rect)

        if let cgImage = context.makeImage() {
            return SKTexture(cgImage: cgImage)
        }
        return SKTexture()
    }
}
