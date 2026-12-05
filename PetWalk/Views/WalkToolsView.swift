import SwiftUI

struct WalkToolsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Binding var equippedOutfit: HeroOutfit?
    let applyOutfit: (HeroOutfit) -> Bool

    @State private var tryOnOutfit: HeroOutfit?
    @State private var showsUnavailableMessage = false

    private var palette: AppPalette { .forScheme(colorScheme) }
    private var previewedOutfit: HeroOutfit? { tryOnOutfit ?? equippedOutfit }
    private var canApply: Bool {
        guard let previewedOutfit, equippedOutfit != nil, previewedOutfit != equippedOutfit else { return false }
        return HeroOutfitCatalog.shared.preview(for: previewedOutfit) != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("人物衣櫥")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("wardrobe_title")

                    if let previewedOutfit, let preview = HeroOutfitCatalog.shared.preview(for: previewedOutfit) {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 260)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 18))
                            .accessibilityLabel("全身預覽，\(previewedOutfit.title)")
                    }

                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 10))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                    layout {
                        ForEach(HeroOutfit.allCases, content: outfitButton)
                    }

                    if showsUnavailableMessage || equippedOutfit == nil {
                        Text("此款服裝暫不可用")
                            .foregroundStyle(palette.error)
                            .accessibilityIdentifier("wardrobe_unavailable")
                    }
                }
                .padding(20)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(palette.text)
            .background(palette.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: wearSelection) {
                    Text("穿上")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 2)
                        .foregroundStyle(canApply ? palette.onAccent : palette.text)
                        .background(canApply ? palette.accent : palette.progressTrack, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canApply)
                .accessibilityIdentifier("wardrobe_apply")
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .background(palette.canvas)
            }
            .navigationTitle("散步工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回", systemImage: "chevron.left") { dismiss() }
                        .accessibilityIdentifier("wardrobe_close")
                }
            }
            .tint(palette.accent)
        }
    }

    private func outfitButton(_ outfit: HeroOutfit) -> some View {
        let image = HeroOutfitCatalog.shared.preview(for: outfit)
        let selected = outfit == previewedOutfit
        let worn = outfit == equippedOutfit
        let status = worn ? "已穿著" : (selected ? "試穿中" : "")
        return Button {
            tryOnOutfit = outfit
            showsUnavailableMessage = false
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 82)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
                Text(outfit.title).font(.subheadline.weight(.semibold))
                if !status.isEmpty {
                    Label(status, systemImage: worn ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                } else if image == nil || equippedOutfit == nil {
                    Text("暫不可用").font(.caption)
                } else {
                    Text("試穿中").font(.caption).hidden().accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(10)
            .foregroundStyle(palette.text)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? palette.accent : palette.border.opacity(0.45), lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(image == nil || equippedOutfit == nil)
        .accessibilityLabel(outfit.title)
        .accessibilityValue(image == nil || equippedOutfit == nil ? "暫不可用" : status)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("wardrobe_outfit_\(outfit.rawValue)")
    }

    private func wearSelection() {
        guard let previewedOutfit, canApply else { return }
        showsUnavailableMessage = !applyOutfit(previewedOutfit)
        if showsUnavailableMessage {
            AccessibilityNotification.Announcement("此款服裝暫不可用").post()
        }
    }
}
