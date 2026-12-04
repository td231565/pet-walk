import CoreMotion
import HealthKit
import SwiftData
import SwiftUI
import UIKit

private enum SettingsStepFormatter {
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

struct SettingsView: View {
    @Bindable var appState: AppState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    private let healthKitService: HealthKitStepProviding
    private let motionAuthStatusProvider: () -> CMAuthorizationStatus
    private let openURLHandler: (URL) -> Void

    @State private var isHealthDataAvailable: Bool = true
    @State private var healthKitStatus: HKAuthorizationRequestStatus?
    @State private var isRequestingHealthKit = false
    @State private var authErrorMessage: String?
    @State private var motionStatus: CMAuthorizationStatus

    init(
        appState: AppState,
        healthKitService: HealthKitStepProviding,
        motionAuthStatusProvider: @escaping () -> CMAuthorizationStatus = { CMMotionActivityManager.authorizationStatus() },
        openURLHandler: @escaping (URL) -> Void = { UIApplication.shared.open($0) }
    ) {
        self.appState = appState
        self.healthKitService = healthKitService
        self.motionAuthStatusProvider = motionAuthStatusProvider
        self.openURLHandler = openURLHandler
        self._motionStatus = State(initialValue: motionAuthStatusProvider())
    }

    private var dailyStepGoalBinding: Binding<Int> {
        Binding(
            get: {
                min(100_000, max(1000, appState.dailyStepGoal))
            },
            set: { newValue in
                let clamped = min(100_000, max(1000, newValue))
                appState.dailyStepGoal = clamped
                try? (appState.modelContext ?? modelContext).save()
            }
        )
    }

    private var palette: AppPalette { .forScheme(colorScheme) }

    var body: some View {
        NavigationStack {
            Form {
                Section("外觀") {
                    Picker("介面主題", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .listRowBackground(palette.surface)
                    .accessibilityIdentifier("settings_app_appearance")
                }

                Section("每日步數目標") {
                    Stepper(value: dailyStepGoalBinding, in: 1000...100_000, step: 500) {
                        HStack {
                            Text("每日目標步數")
                            Spacer()
                            Text("\(SettingsStepFormatter.string(from: dailyStepGoalBinding.wrappedValue)) 步")
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        }
                    }
                    .listRowBackground(palette.surface)
                    .accessibilityIdentifier("settings_goal_control")
                }

                Section("授權與權限管理") {
                    healthKitStatusRow
                        .listRowBackground(palette.surface)

                    HStack {
                        Text("動作與健身 (CoreMotion)")
                        Spacer()
                        Text(coreMotionStatusText)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .listRowBackground(palette.surface)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings_coremotion_status")

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURLHandler(url)
                        }
                    } label: {
                        Label("前往 iOS 系統設定", systemImage: "arrow.up.forward.app")
                    }
                    .listRowBackground(palette.surface)
                    .accessibilityIdentifier("settings_system_settings_btn")

                    if let authErrorMessage, !authErrorMessage.isEmpty {
                        Text(authErrorMessage)
                            .font(.footnote)
                            .foregroundStyle(palette.error)
                            .listRowBackground(palette.errorSurface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.canvas.ignoresSafeArea())
            .navigationTitle("設定")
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
            .onChange(of: appState.dailyStepGoal) { _, newValue in
                let clamped = min(100_000, max(1000, newValue))
                if clamped != newValue {
                    appState.dailyStepGoal = clamped
                }
                try? (appState.modelContext ?? modelContext).save()
            }
            .task {
                await refreshPermissionStatuses()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await refreshPermissionStatuses()
                    }
                }
            }
        }
        .tint(palette.accent)
    }

    @ViewBuilder
    private var healthKitStatusRow: some View {
        if isHealthDataAvailable && healthKitStatus == .shouldRequest {
            Button {
                Task {
                    await requestHealthKitAuthorization()
                }
            } label: {
                HStack {
                    Text("HealthKit 步數授權")
                        .foregroundStyle(.primary)
                    Spacer()
                    if isRequestingHealthKit {
                        ProgressView()
                    } else {
                        Text("請求授權")
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .disabled(isRequestingHealthKit)
            .accessibilityIdentifier("settings_healthkit_status")
        } else {
            HStack {
                Text("HealthKit 步數授權")
                Spacer()
                Text(healthKitStatusText)
                    .foregroundStyle(palette.secondaryText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings_healthkit_status")
        }
    }

    private var healthKitStatusText: String {
        guard isHealthDataAvailable else {
            return "此裝置不支援"
        }
        switch healthKitStatus {
        case .shouldRequest:
            return "尚未請求授權"
        case .unnecessary:
            return "已設定（請於系統設定確認）"
        case .unknown:
            return "狀態未知"
        case nil:
            return "檢查中..."
        @unknown default:
            return "狀態未知"
        }
    }

    private var coreMotionStatusText: String {
        switch motionStatus {
        case .authorized:
            return "已授權"
        case .denied:
            return "已拒絕"
        case .restricted:
            return "受限制"
        case .notDetermined:
            return "尚未決定"
        @unknown default:
            return "未知狀態"
        }
    }

    private func refreshPermissionStatuses(preservingError: Bool = false) async {
        motionStatus = motionAuthStatusProvider()
        let available = healthKitService.isHealthDataAvailable
        isHealthDataAvailable = available
        guard available else {
            healthKitStatus = nil
            return
        }
        do {
            healthKitStatus = try await healthKitService.authorizationRequestStatus()
            if !preservingError {
                authErrorMessage = nil
            }
        } catch {
            healthKitStatus = .unknown
            authErrorMessage = error.localizedDescription
        }
    }

    private func requestHealthKitAuthorization() async {
        guard !isRequestingHealthKit else { return }
        isRequestingHealthKit = true
        defer { isRequestingHealthKit = false }
        var didThrow = false
        do {
            try await healthKitService.requestAuthorization()
            authErrorMessage = nil
        } catch {
            didThrow = true
            authErrorMessage = error.localizedDescription
        }
        await refreshPermissionStatuses(preservingError: didThrow)
    }
}
