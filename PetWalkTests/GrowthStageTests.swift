import XCTest
import SwiftData
@testable import PetWalk

final class GrowthStageTests: XCTestCase {
    func testStageThresholdsAndNegativeInput() {
        XCTAssertEqual(GrowthStage.stage(for: -10), .egg)
        XCTAssertEqual(GrowthStage.stage(for: 0), .egg)
        XCTAssertEqual(GrowthStage.stage(for: 1500), .egg)
        XCTAssertEqual(GrowthStage.stage(for: 1501), .juvenile)
        XCTAssertEqual(GrowthStage.stage(for: 8000), .juvenile)
        XCTAssertEqual(GrowthStage.stage(for: 8001), .youth)
        XCTAssertEqual(GrowthStage.stage(for: 19000), .youth)
        XCTAssertEqual(GrowthStage.stage(for: 19001), .prime)
        XCTAssertEqual(GrowthStage.stage(for: 34000), .prime)
        XCTAssertEqual(GrowthStage.stage(for: 34001), .final)
        XCTAssertEqual(GrowthStage.stage(for: 100000), .final)
    }

    func testDisplayNamesAssetKeysAndUpperBounds() {
        XCTAssertEqual(GrowthStage.egg.displayName, "蛋")
        XCTAssertEqual(GrowthStage.juvenile.displayName, "幼年期")
        XCTAssertEqual(GrowthStage.youth.displayName, "青年期")
        XCTAssertEqual(GrowthStage.prime.displayName, "壯年期")
        XCTAssertEqual(GrowthStage.final.displayName, "完全期")

        XCTAssertEqual(GrowthStage.egg.assetStageKey, "egg")
        XCTAssertEqual(GrowthStage.juvenile.assetStageKey, "juvenile")
        XCTAssertEqual(GrowthStage.youth.assetStageKey, "youth")
        XCTAssertEqual(GrowthStage.prime.assetStageKey, "prime")
        XCTAssertEqual(GrowthStage.final.assetStageKey, "final")

        XCTAssertEqual(GrowthStage.egg.upperBoundSteps, 1500)
        XCTAssertEqual(GrowthStage.juvenile.upperBoundSteps, 8000)
        XCTAssertEqual(GrowthStage.youth.upperBoundSteps, 19000)
        XCTAssertEqual(GrowthStage.prime.upperBoundSteps, 34000)
        XCTAssertNil(GrowthStage.final.upperBoundSteps)
    }

    func testProgressBoundariesAndMidpoints() {
        XCTAssertEqual(GrowthStage.progress(for: -10), 0.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 750), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 1500), 1.0, accuracy: 1e-6)

        XCTAssertEqual(GrowthStage.progress(for: 1501), 1.0 / 6500.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 4750), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 8000), 1.0, accuracy: 1e-6)

        XCTAssertEqual(GrowthStage.progress(for: 8001), 1.0 / 11000.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 13500), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 19000), 1.0, accuracy: 1e-6)

        XCTAssertEqual(GrowthStage.progress(for: 19001), 1.0 / 15000.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 26500), 0.5, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 34000), 1.0, accuracy: 1e-6)

        XCTAssertEqual(GrowthStage.progress(for: 34001), 1.0, accuracy: 1e-6)
        XCTAssertEqual(GrowthStage.progress(for: 100000), 1.0, accuracy: 1e-6)
    }
}

final class PetRecordContainerTests: XCTestCase {
    @MainActor
    func testMakePetWalkContainerInMemoryIsolation() throws {
        let container1 = try PetWalkModelContainerFactory.makePetWalkContainer(inMemory: true)
        let container2 = try PetWalkModelContainerFactory.makePetWalkContainer(inMemory: true)

        let context1 = ModelContext(container1)
        let seeded = try PetWalkModelContainerFactory.seedInitialStateIfNeeded(in: context1)
        XCTAssertEqual(seeded.activePet.breedId, "rabbit_mix")

        let context2 = ModelContext(container2)
        let petsInContainer2 = try context2.fetch(FetchDescriptor<PetRecord>())
        let statesInContainer2 = try context2.fetch(FetchDescriptor<AppState>())
        XCTAssertTrue(petsInContainer2.isEmpty)
        XCTAssertTrue(statesInContainer2.isEmpty)
    }

    @MainActor
    func testSeedInitialStateCreatesV1DefaultRabbitAndSingletonAppState() throws {
        let container = try PetWalkModelContainerFactory.makePetWalkContainer(inMemory: true)
        let context = ModelContext(container)

        let seeded = try PetWalkModelContainerFactory.seedInitialStateIfNeeded(in: context)

        let readContext = ModelContext(container)
        let pets = try readContext.fetch(FetchDescriptor<PetRecord>())
        let states = try readContext.fetch(FetchDescriptor<AppState>())

        XCTAssertEqual(pets.count, 1)
        let pet = try XCTUnwrap(pets.first)
        XCTAssertEqual(pet.id, seeded.activePet.id)
        XCTAssertEqual(pet.breedId, "rabbit_mix")
        XCTAssertEqual(pet.species, "rabbit")
        XCTAssertEqual(pet.tierLevel, 0)
        XCTAssertEqual(pet.slotType, "ground")
        XCTAssertEqual(pet.accumulatedSteps, 0)
        XCTAssertEqual(pet.growthStage, .egg)
        XCTAssertEqual(pet.displayName, "米克斯兔")

        XCTAssertEqual(states.count, 1)
        let state = try XCTUnwrap(states.first)
        XCTAssertEqual(state.id, "singleton")
        XCTAssertEqual(state.dailyStepGoal, 8000)
        XCTAssertEqual(state.totalLifetimeSteps, 0)
        XCTAssertEqual(state.lastSyncedDateKey, "")
        XCTAssertEqual(state.lastSyncedDaySteps, 0)
        XCTAssertFalse(state.hasEstablishedBaseline)
        XCTAssertEqual(state.activePetId, seeded.activePet.id)
    }

    @MainActor
    func testSeedInitialStateIsIdempotent() throws {
        let container = try PetWalkModelContainerFactory.makePetWalkContainer(inMemory: true)
        let context = ModelContext(container)

        let first = try PetWalkModelContainerFactory.seedInitialStateIfNeeded(in: context)
        first.activePet.accumulatedSteps = 500
        first.appState.totalLifetimeSteps = 500
        try context.save()

        let second = try PetWalkModelContainerFactory.seedInitialStateIfNeeded(in: context)

        let pets = try context.fetch(FetchDescriptor<PetRecord>())
        let states = try context.fetch(FetchDescriptor<AppState>())

        XCTAssertEqual(pets.count, 1)
        XCTAssertEqual(states.count, 1)
        XCTAssertEqual(second.activePet.id, first.activePet.id)
        XCTAssertEqual(second.activePet.accumulatedSteps, 500)
        XCTAssertEqual(second.appState.id, "singleton")
        XCTAssertEqual(second.appState.totalLifetimeSteps, 500)
        XCTAssertEqual(second.appState.activePetId, first.activePet.id)
    }

    func testPetRecordComputedGrowthStageAndDisplayName() {
        let rabbit = PetRecord(breedId: "rabbit_mix", species: "rabbit", accumulatedSteps: 1500)
        XCTAssertEqual(rabbit.growthStage, .egg)
        XCTAssertEqual(rabbit.displayName, "米克斯兔")

        rabbit.accumulatedSteps = 1501
        XCTAssertEqual(rabbit.growthStage, .juvenile)

        rabbit.accumulatedSteps = 8001
        XCTAssertEqual(rabbit.growthStage, .youth)

        rabbit.accumulatedSteps = 19001
        XCTAssertEqual(rabbit.growthStage, .prime)

        rabbit.accumulatedSteps = 34001
        XCTAssertEqual(rabbit.growthStage, .final)

        let cat = PetRecord(breedId: "cat_mix", species: "cat")
        XCTAssertEqual(cat.displayName, "米克斯貓")

        let dog = PetRecord(breedId: "dog_mix", species: "dog")
        XCTAssertEqual(dog.displayName, "米克斯狗")
    }
}
