import Foundation
import SwiftData

@Model
final class PetRecord {
    @Attribute(.unique) var id: UUID
    var breedId: String
    var species: String
    var tierLevel: Int
    var slotType: String
    var accumulatedSteps: Int
    var createdAt: Date

    var growthStage: GrowthStage {
        GrowthStage.stage(for: accumulatedSteps)
    }

    var displayName: String {
        switch breedId {
        case "rabbit_mix":
            return "米克斯兔"
        case "cat_mix":
            return "米克斯貓"
        case "dog_mix":
            return "米克斯狗"
        default:
            return breedId
        }
    }

    init(
        id: UUID = UUID(),
        breedId: String = "rabbit_mix",
        species: String = "rabbit",
        tierLevel: Int = 0,
        slotType: String = "ground",
        accumulatedSteps: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.breedId = breedId
        self.species = species
        self.tierLevel = tierLevel
        self.slotType = slotType
        self.accumulatedSteps = accumulatedSteps
        self.createdAt = createdAt
    }
}
