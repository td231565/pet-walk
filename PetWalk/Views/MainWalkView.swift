import CoreMotion
import HealthKit
import SpriteKit
import SwiftData
import SwiftUI

private enum MainWalkStepFormatter {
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

private struct CapsuleGrowthProgressViewStyle: ProgressViewStyle {
    let palette: AppPalette

    func makeBody(configuration: Configuration) -> some View {
        let fraction = min(1.0, max(0.0, configuration.fractionCompleted ?? 0.0))
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(palette.progressTrack)
                Capsule(style: .continuous)
                    .fill(palette.accent)
                    .frame(width: max(fraction > 0 ? 12 : 0, geometry.size.width * fraction))
            }
        }
        .frame(height: 12)
    }
}

struct MainWalkView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Query private var appStates: [AppState]
    @Query(sort: \PetRecord.createdAt, order: .forward) private var pets: [PetRecord]

    private let coordinator: StepSyncCoordinator
    private let motionService: MotionStateService
    private let healthKitService: HealthKitStepProviding
    private let motionAuthStatusProvider: () -> CMAuthorizationStatus

    @State private var walkScene = WalkScene(size: CGSize(width: 393, height: 852))
    @State private var isShowingPetPicker = false
    @State private var isShowingWalkTools = false
    @State private var equippedOutfit: HeroOutfit?
    private let outfitPreference = HeroOutfitPreference(defaults: .standard)
    @State private var isShowingSettings = false
    @State private var fallbackAppState: AppState?

    init(
        coordinator: StepSyncCoordinator,
        motionService: MotionStateService,
        healthKitService: HealthKitStepProviding,
        motionAuthStatusProvider: @escaping () -> CMAuthorizationStatus = { CMMotionActivityManager.authorizationStatus() }
    ) {
        self.coordinator = coordinator
        self.motionService = motionService
        self.healthKitService = healthKitService
        self.motionAuthStatusProvider = motionAuthStatusProvider
    }

    private var currentAppState: AppState? {
        appStates.first(where: { $0.id == AppState.singletonID }) ?? appStates.first ?? fallbackAppState
    }

    private var activePet: PetRecord? {
        if let activeId = currentAppState?.activePetId,
           let matched = pets.first(where: { $0.id == activeId }) {
            return matched
        }
        return pets.first
    }

    private var stageProgress: Double {
        GrowthStage.progress(for: activePet?.accumulatedSteps ?? 0)
    }

    private var palette: AppPalette { .forScheme(colorScheme) }

    var body: some View {
        ZStack {
            SpriteView(scene: walkScene, isPaused: scenePhase == .background)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            VStack {
                hudCard
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                Spacer()

                bottomActionBar
                    .padding(.horizontal, 28)
                    .padding(.bottom, 16)
            }
        }
        .onAppear {
            equippedOutfit = outfitPreference.restore(apply: walkScene.applyOutfit)
            syncScene()
        }
        .onChange(of: motionService.currentState) { _, _ in
            syncScene()
        }
        .onChange(of: activePet?.id) { _, _ in
            syncScene()
        }
        .onChange(of: activePet?.accumulatedSteps) { _, _ in
            syncScene()
        }
        .onChange(of: activePet?.breedId) { _, _ in
            syncScene()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                syncScene()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            syncScene()
        }
        .sheet(isPresented: $isShowingPetPicker, onDismiss: resumeWalkAfterSheet) {
            PetPickerSheet(
                coordinator: coordinator,
                activePetId: activePet?.id ?? currentAppState?.activePetId ?? UUID()
            ) {
                syncScene()
            }
        }
        .sheet(isPresented: $isShowingSettings, onDismiss: {
            resumeWalkAfterSheet()
            if !PetWalkApp.isRunningUnitTests {
                Task {
                    try? await coordinator.syncNow()
                }
            }
        }) {
            if let appState = currentAppState {
                SettingsView(
                    appState: appState,
                    healthKitService: healthKitService,
                    motionAuthStatusProvider: motionAuthStatusProvider
                )
            }
        }
        .fullScreenCover(isPresented: $isShowingWalkTools, onDismiss: resumeWalkAfterSheet) {
            WalkToolsView(equippedOutfit: $equippedOutfit) { outfit in
                guard outfitPreference.equip(outfit, apply: walkScene.applyOutfit) else { return false }
                equippedOutfit = outfit
                return true
            }
        }
    }

    private var hudCard: some View {
        let formattedToday = MainWalkStepFormatter.string(from: coordinator.todayDisplaySteps)
        let progressPercent = Int((stageProgress * 100).rounded())

        return VStack(spacing: 12) {
            Text("今日步數 \(formattedToday)")
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(palette.text)
                .accessibilityIdentifier("hud_today_steps")

            ProgressView(value: stageProgress)
                .progressViewStyle(CapsuleGrowthProgressViewStyle(palette: palette))
                .accessibilityIdentifier("hud_progress_bar")
                .accessibilityValue("\(progressPercent)%")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(petStatusText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityIdentifier("hud_pet_status")

                Spacer(minLength: 8)

                Text(petStepsText)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityIdentifier("hud_pet_steps")
            }

            if let errorMessage = coordinator.lastSyncErrorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.error)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(walkSurface(RoundedRectangle(cornerRadius: 24, style: .continuous)))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
    }

    private var petStatusText: String {
        guard let pet = activePet else {
            return "載入中..."
        }
        return "\(pet.displayName) · \(pet.growthStage.displayName)"
    }

    private var petStepsText: String {
        guard let pet = activePet else {
            return "0 / 1,500 步"
        }
        let formattedSteps = MainWalkStepFormatter.string(from: pet.accumulatedSteps)
        if let cap = pet.growthStage.progressTargetSteps {
            let formattedCap = MainWalkStepFormatter.string(from: cap)
            return "\(formattedSteps) / \(formattedCap) 步"
        } else {
            return "已完全成長 · \(formattedSteps) 步"
        }
    }

    private var bottomActionBar: some View {
        HStack {
            Button {
                isShowingPetPicker = true
            } label: {
                ZStack {
                    frostedButtonCircle
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(palette.text)
                                .padding(3)
                                .background(walkSurface(Circle()))
                                .offset(x: 6, y: 4)
                        }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("btn_switch_pet")
            .accessibilityLabel("切換跟隨寵物")

            Spacer()

            Button {
                isShowingWalkTools = true
            } label: {
                ZStack(alignment: .bottom) {
                    frostedButtonCircle
                    Image(systemName: "hanger")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .frame(width: 62, height: 62)

                    Text("散步工具")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(walkSurface(Capsule(style: .continuous)))
                        .offset(y: 6)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("btn_walk_tools")
            .accessibilityLabel("散步工具")

            Spacer()

            Button {
                if currentAppState == nil, let seeded = try? coordinator.bootstrapIfNeeded() {
                    fallbackAppState = seeded.appState
                }
                if currentAppState != nil {
                    isShowingSettings = true
                }
            } label: {
                ZStack {
                    frostedButtonCircle
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(palette.text)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("btn_settings")
            .accessibilityLabel("設定")
        }
    }

    private var frostedButtonCircle: some View {
        walkSurface(Circle())
            .frame(width: 62, height: 62)
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }

    private func walkSurface<S: InsettableShape>(_ shape: S) -> some View {
        let tintOpacity = colorScheme == .dark ? 0.96 : 0.88
        return shape.fill(.regularMaterial)
            .overlay(shape.fill(palette.surface.opacity(tintOpacity)))
            .overlay(shape.strokeBorder(palette.border.opacity(0.36), lineWidth: 1))
    }

    private func resumeWalkAfterSheet() {
        if scenePhase == .active && !PetWalkApp.isRunningUnitTests {
            motionService.restartMonitoring()
        }
        syncScene()
    }

    private func syncScene() {
        walkScene.update(
            motionState: motionService.currentState,
            holidayTheme: HolidayTheme.theme(for: Date()),
            activePet: activePet
        )
    }
}
