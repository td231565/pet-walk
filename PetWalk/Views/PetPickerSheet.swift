import SwiftData
import SwiftUI

private enum PetPickerStepFormatter {
    static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    static func string(from steps: Int) -> String {
        formatter.string(from: NSNumber(value: steps)) ?? "\(steps)"
    }
}

struct PetPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \PetRecord.createdAt, order: .forward) private var pets: [PetRecord]
    @Query private var appStates: [AppState]

    private let coordinator: StepSyncCoordinator
    private let activePetId: UUID
    private let onDidSwitch: (() -> Void)?

    @State private var isSwitching = false
    @State private var switchErrorMessage: String?

    init(
        coordinator: StepSyncCoordinator,
        activePetId: UUID,
        onDidSwitch: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.activePetId = activePetId
        self.onDidSwitch = onDidSwitch
    }

    private var resolvedActivePetId: UUID {
        appStates.first(where: { $0.id == AppState.singletonID })?.activePetId
            ?? appStates.first?.activePetId
            ?? activePetId
    }

    private var palette: AppPalette { .forScheme(colorScheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("選擇要一起散步的寵物，切換前會先結算目前步數。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 4)

                    if let switchErrorMessage, !switchErrorMessage.isEmpty {
                        Text(switchErrorMessage)
                            .font(.footnote)
                            .foregroundStyle(palette.error)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(palette.errorSurface)
                            )
                    }

                    ForEach(pets) { pet in
                        let isActive = (pet.id == resolvedActivePetId)
                        HStack(spacing: 12) {
                            Button {
                                handleSelect(pet: pet, isActive: isActive)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(pet.displayName)
                                            .font(.headline)
                                            .foregroundStyle(palette.text)

                                        Text("\(pet.growthStage.displayName) · \(PetPickerStepFormatter.string(from: pet.accumulatedSteps)) 步")
                                            .font(.subheadline)
                                            .monospacedDigit()
                                            .foregroundStyle(palette.secondaryText)
                                    }

                                    Spacer(minLength: 8)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("picker_row_\(pet.id.uuidString)")

                            if isActive {
                                Text("跟隨中")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.onAccent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule(style: .continuous).fill(palette.accent))
                                    .accessibilityIdentifier("picker_active_badge")
                            }
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(palette.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(isActive ? palette.accent : palette.border.opacity(0.24), lineWidth: 1)
                        )
                    }
                }
                .padding()
            }
            .background(palette.canvas.ignoresSafeArea())
            .navigationTitle("選擇跟隨寵物")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(palette.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") {
                        dismiss()
                    }
                }
            }
        }
        .tint(palette.accent)
    }

    private func handleSelect(pet: PetRecord, isActive: Bool) {
        guard !isActive else { return }
        guard !isSwitching else { return }
        guard !coordinator.isSyncing else {
            switchErrorMessage = StepSyncCoordinatorError.syncInProgress.localizedDescription
            return
        }

        switchErrorMessage = nil
        isSwitching = true

        Task { @MainActor in
            defer { isSwitching = false }
            do {
                try await coordinator.switchActivePet(to: pet.id)
                onDidSwitch?()
                dismiss()
            } catch {
                switchErrorMessage = error.localizedDescription
            }
        }
    }
}
