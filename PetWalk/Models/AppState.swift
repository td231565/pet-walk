import Foundation
import SwiftData

@Model
final class AppState {
    static let singletonID = "singleton"

    @Attribute(.unique) var id: String
    var dailyStepGoal: Int
    var totalLifetimeSteps: Int
    var lastSyncedDateKey: String
    var lastSyncedDaySteps: Int
    var hasEstablishedBaseline: Bool
    var activePetId: UUID

    init(
        id: String = AppState.singletonID,
        dailyStepGoal: Int = 8000,
        totalLifetimeSteps: Int = 0,
        lastSyncedDateKey: String = "",
        lastSyncedDaySteps: Int = 0,
        hasEstablishedBaseline: Bool = false,
        activePetId: UUID
    ) {
        self.id = id
        self.dailyStepGoal = dailyStepGoal
        self.totalLifetimeSteps = totalLifetimeSteps
        self.lastSyncedDateKey = lastSyncedDateKey
        self.lastSyncedDaySteps = lastSyncedDaySteps
        self.hasEstablishedBaseline = hasEstablishedBaseline
        self.activePetId = activePetId
    }
}

enum PetWalkModelContainerFactory {
    static let schema = Schema([
        AppState.self,
        PetRecord.self,
    ])

    static func makePetWalkContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @discardableResult
    static func seedInitialStateIfNeeded(in context: ModelContext) throws -> (appState: AppState, activePet: PetRecord) {
        var pets = try context.fetch(
            FetchDescriptor<PetRecord>(sortBy: [SortDescriptor(\.createdAt, order: .forward)])
        )
        let appStates = try context.fetch(FetchDescriptor<AppState>())
        var didMutate = false

        let fallbackPet: PetRecord
        if let existingFirstPet = pets.first {
            fallbackPet = existingFirstPet
        } else {
            let defaultPet = PetRecord()
            context.insert(defaultPet)
            pets = [defaultPet]
            fallbackPet = defaultPet
            didMutate = true
        }

        let appState: AppState
        if let existingState = appStates.first(where: { $0.id == AppState.singletonID }) ?? appStates.first {
            appState = existingState
            if !pets.contains(where: { $0.id == existingState.activePetId }) {
                existingState.activePetId = fallbackPet.id
                didMutate = true
            }
        } else {
            let newState = AppState(activePetId: fallbackPet.id)
            context.insert(newState)
            appState = newState
            didMutate = true
        }

        if didMutate {
            try context.save()
        }

        let activePet = pets.first(where: { $0.id == appState.activePetId }) ?? fallbackPet
        return (appState, activePet)
    }
}
