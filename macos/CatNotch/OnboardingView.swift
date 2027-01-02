import AppKit
import CatNotchCore
import SwiftUI

/// Notch-native onboarding flow rendered directly inside the expanded notch.
struct OnboardingView: View {
    var model: NotchModel
    let initialDraft: OnboardingDraft
    let detectedProviders: Set<LimitsProvider>
    let onChoosePhoto: () -> URL?
    let onSkip: () -> Void
    let onFinish: (OnboardingDraft) -> Void

    @State private var draft: OnboardingDraft
    @State private var step: OnboardingStep
    @State private var direction: NotchLayout.PageDirection = .forward
    @State private var completionDriver = CompanionDriver()
    @State private var completionStarted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        model: NotchModel,
        initialDraft: OnboardingDraft,
        detectedProviders: Set<LimitsProvider>,
        onChoosePhoto: @escaping () -> URL?,
        onSkip: @escaping () -> Void,
        onFinish: @escaping (OnboardingDraft) -> Void,
        initialStep: OnboardingStep = .features
    ) {
        self.model = model
        self.initialDraft = initialDraft
        self.detectedProviders = detectedProviders
        self.onChoosePhoto = onChoosePhoto
        self.onSkip = onSkip
        self.onFinish = onFinish
        _draft = State(initialValue: initialDraft)
        _step = State(initialValue: initialStep)
    }

    private var accentColor: Color {
        Color(hex: draft.accentHex)
    }

    private var coatHex: UInt32? {
        draft.catAccent.map(draft.flavor.accent(named:))
    }

    private var previewPhoto: FileRef? {
        draft.pendingPhotoURL.map { FileRef(url: $0) } ?? model.photo
    }

    var body: some View {
        ZStack(alignment: .top) {
            stepContent
                .id(step)
                .transition(stepTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            model.onboardingStep = step
            syncPreview()
        }
        .onChange(of: step) { _, newStep in
            model.onboardingStep = newStep
        }
        .onChange(of: draft) { _, _ in
            syncPreview()
        }
        .onKeyPress(.escape) {
            onSkip()
            return .handled
        }
        .onKeyPress(.return) {
            handleReturnKey()
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .features: featuresStep
        case .aiUsage: aiUsageStep
        case .appearance: appearanceStep
        case .complete: completionStep
        }
    }

    private var stepTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let edge: Edge = direction == .forward ? .trailing : .leading
        let opposite: Edge = direction == .forward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: edge).combined(with: .opacity),
            removal: .move(edge: opposite).combined(with: .opacity)
        )
    }

    private func navigate(to target: OnboardingStep, forward: Bool) {
        direction = forward ? .forward : .backward
        withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) {
            step = target
        }
    }

    private func handleReturnKey() -> KeyPress.Result {
        switch step {
        case .features:
            if let next = draft.nextStep(after: .features) { navigate(to: next, forward: true) }
            return .handled
        case .aiUsage:
            if let next = draft.nextStep(after: .aiUsage) { navigate(to: next, forward: true) }
            return .handled
        case .appearance:
            navigate(to: .complete, forward: true)
            return .handled
        case .complete:
            return .ignored
        }
    }

    // MARK: - Step 1: What do you need?

    private var featuresStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title: "What do you need?", subtitle: "Pick what appears in your notch")

            HStack(spacing: 8) {
                ForEach(OnboardingFeature.allCases) { feature in
                    FeatureCard(
                        feature: feature,
                        selected: draft.features.contains(feature),
                        accent: accentColor
                    ) {
                        withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                            if draft.features.contains(feature) {
                                draft.features.remove(feature)
                            } else {
                                draft.features.insert(feature)
                                if feature == .aiAgents { draft.keepSessionsOff = false }
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                subtleButton("Skip", action: onSkip)
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                secondaryButton("Use Recommended") {
                    var recommended = OnboardingDraft.recommended(detectedProviders: detectedProviders)
                    recommended.hookApps = initialDraft.hookApps
                    draft = recommended
                    navigate(to: .complete, forward: true)
                }
                primaryButton("Next") {
                    if let next = draft.nextStep(after: .features) {
                        navigate(to: next, forward: true)
                    }
                }
            }
        }
    }

    // MARK: - Step 2: AI Agents

    private var aiUsageStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title: "AI Agents", subtitle: "Choose tools for usage showcase & prompts")

            HStack(spacing: 8) {
                ForEach(LimitsProvider.allCases, id: \.self) { provider in
                    ProviderCard(
                        provider: provider,
                        selected: draft.usageProviders.contains(provider),
                        detected: detectedProviders.contains(provider),
                        accent: accentColor
                    ) {
                        withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                            if draft.usageProviders.contains(provider) {
                                draft.usageProviders.remove(provider)
                            } else {
                                draft.usageProviders.insert(provider)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Notch prompts & approvals (writes local hook config)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                HStack(spacing: 6) {
                    ForEach(AIApp.allCases, id: \.self) { app in
                        HookAppChip(
                            app: app,
                            selected: draft.hookApps.contains(app),
                            detected: detectedProviders.contains(app.limitsProvider),
                            accent: accentColor
                        ) {
                            withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                if draft.hookApps.contains(app) {
                                    draft.hookApps.remove(app)
                                } else {
                                    draft.hookApps.insert(app)
                                }
                            }
                        }
                    }
                }
            }

            Text("Usage shows on Home; hooks let agents ask in the Notch. Change anytime in Settings.")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true) // wraps rather than cuts off

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                subtleButton("Back") {
                    if let prev = draft.previousStep(before: .aiUsage) {
                        navigate(to: prev, forward: false)
                    }
                }
                subtleButton("Skip", action: onSkip)
                Spacer()
                primaryButton("Next") {
                    if let next = draft.nextStep(after: .aiUsage) {
                        navigate(to: next, forward: true)
                    }
                }
            }
        }
    }

    // MARK: - Step 3: Appearance

    private var appearanceStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            header(title: "Appearance", subtitle: nil)

            HStack(alignment: .center, spacing: 16) {
                VStack(spacing: 5) {
                    if draft.companion == .photo, let image = CompanionTile.thumbnail(previewPhoto) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 48)
                            .clipShape(Circle())
                    } else {
                        CompanionStill(
                            character: draft.companion == .photo ? .catppuccin : draft.companion,
                            flavor: draft.flavor,
                            coat: coatHex,
                            size: 48
                        )
                    }
                    Text(draft.companion.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                .frame(width: 82)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("Style")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 40, alignment: .leading)
                        HStack(spacing: 4) {
                            ForEach(NotchStyle.allCases, id: \.self) { style in
                                segmentedPill(style.label, selected: draft.style == style) {
                                    withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                        draft.style = style
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text("Theme")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 40, alignment: .leading)
                        HStack(spacing: 4) {
                            ForEach(Flavor.allCases, id: \.self) { flavor in
                                segmentedPill(flavor.label, selected: draft.flavor == flavor) {
                                    withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                        draft.flavor = flavor
                                        draft.customFill = nil
                                        draft.rimAccent = flavor.accents.first?.hex
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text("Rim")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 40, alignment: .leading)
                        HStack(spacing: 5) {
                            Button {
                                withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                    draft.rimAccent = nil
                                }
                            } label: {
                                Circle()
                                    .strokeBorder(.white.opacity(draft.rimAccent == nil ? 0.9 : 0.25), lineWidth: draft.rimAccent == nil ? 1.8 : 1)
                                    .background(Circle().fill(.white.opacity(0.06)))
                                    .frame(width: 14, height: 14)
                                    .overlay {
                                        Image(systemName: "slash.circle")
                                            .font(.system(size: 8))
                                            .foregroundStyle(.white.opacity(0.55))
                                    }
                            }
                            .buttonStyle(.tactile(.icon))
                            .help("No rim")
                            .accessibilityLabel("No rim")

                            ForEach(draft.flavor.accents, id: \.name) { item in
                                Button {
                                    withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                        draft.rimAccent = item.hex
                                    }
                                } label: {
                                    Circle()
                                        .fill(Color(hex: item.hex))
                                        .frame(width: 14, height: 14)
                                        .overlay(
                                            Circle().strokeBorder(.white.opacity(draft.rimAccent == item.hex ? 0.95 : 0.15), lineWidth: draft.rimAccent == item.hex ? 1.8 : 1)
                                        )
                                }
                                .buttonStyle(.tactile(.icon))
                                .help(item.name)
                                .accessibilityLabel(item.name)
                            }
                        }
                    }

                    if draft.style != .black {
                        HStack(spacing: 8) {
                            Text("Opacity")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
                            Slider(value: $draft.opacity, in: 0.2...1, step: 0.05)
                                .controlSize(.mini)
                            Text("\(Int((draft.opacity * 100).rounded()))%")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.6))
                                .frame(width: 30, alignment: .trailing)
                        }
                        .transition(.opacity)
                    }

                    HStack(spacing: 2) {
                        ForEach(CompanionCharacter.allCases, id: \.self) { character in
                            let chosen = draft.companion == character
                            Button {
                                if character == .photo, let url = onChoosePhoto() {
                                    withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                        draft.pendingPhotoURL = url
                                        draft.companion = .photo
                                    }
                                    return
                                } else if character == .photo, previewPhoto == nil {
                                    return
                                }
                                withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                    draft.companion = character
                                }
                            } label: {
                                Group {
                                    if character == .photo {
                                        if let img = CompanionTile.thumbnail(previewPhoto) {
                                            Image(nsImage: img).resizable().scaledToFill().frame(width: 18, height: 18).clipShape(Circle())
                                        } else {
                                            Image(systemName: "photo.badge.plus").font(.system(size: 11))
                                        }
                                    } else {
                                        CompanionStill(character: character, flavor: draft.flavor, coat: coatHex, size: 18)
                                    }
                                }
                                .opacity(chosen ? 1 : 0.55)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(.white.opacity(chosen ? 0.16 : 0)))
                            }
                            .buttonStyle(.tactile(.icon))
                            .help(character.label)
                            .accessibilityLabel(character.label)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                subtleButton("Back") {
                    if let prev = draft.previousStep(before: .appearance) {
                        navigate(to: prev, forward: false)
                    }
                }
                subtleButton("Skip", action: onSkip)
                Spacer()
                primaryButton("Finish") {
                    navigate(to: .complete, forward: true)
                }
            }
        }
    }

    // MARK: - Step 4: Completion

    private var completionStep: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if draft.companion == .photo, let image = CompanionTile.thumbnail(previewPhoto) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 46, height: 46)
                        .clipShape(Circle())
                } else if reduceMotion || draft.companion == .photo {
                    CompanionStill(
                        character: draft.companion == .photo ? .catppuccin : draft.companion,
                        flavor: draft.flavor,
                        coat: coatHex,
                        size: 46
                    )
                } else {
                    CompanionCat(
                        driver: completionDriver,
                        look: CompanionLook(
                            character: draft.companion,
                            flavor: draft.flavor,
                            coat: coatHex
                        ),
                        box: 46
                    )
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text("You're all set")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text("Hover the notch anytime")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
        .task {
            guard !completionStarted else { return }
            completionStarted = true
            if !reduceMotion {
                completionDriver.burst()
                completionDriver.sim.poke()
            }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 550 : 900))
            guard !Task.isCancelled else { return }
            onFinish(draft)
        }
    }

    // MARK: - Shared UI Helpers

    private func header(title: String, subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            Spacer()
            progressDots
        }
    }

    private var progressDots: some View {
        let visibleSteps = draft.steps.filter { $0 != .complete }
        return HStack(spacing: 4) {
            ForEach(visibleSteps, id: \.self) { item in
                let active = item == step
                Capsule()
                    .fill(active ? accentColor : .white.opacity(0.22))
                    .frame(width: active ? 12 : 5, height: 5)
                    .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: step)
            }
        }
        .accessibilityHidden(true)
    }

    private func segmentedPill(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(selected ? .white : .white.opacity(0.62))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.white.opacity(selected ? 0.16 : 0.05))
                )
        }
        .buttonStyle(.tactile(.pill))
    }

    private func subtleButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.tactile(.pill))
    }

    private func secondaryButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(.white.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )
        }
        .buttonStyle(.tactile(.pill))
    }

    private func primaryButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.black.opacity(0.9))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accentColor)
                )
        }
        .buttonStyle(.tactile(.pill))
    }

    private func syncPreview() {
        model.style = draft.style
        model.flavor = draft.flavor
        model.tint = NotchTint(fill: draft.customFill, rim: draft.rimAccent, opacity: draft.opacity)
        model.character = draft.companion
        model.accentCharacter = draft.companion == .photo ? .catppuccin : draft.companion
        model.coatName = draft.catAccent
        if let pending = draft.pendingPhotoURL {
            model.photo = FileRef(url: pending)
        }
    }
}

private struct FeatureCard: View {
    let feature: OnboardingFeature
    let selected: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: feature.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selected ? .white : .white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)

                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(accent)
                    }
                }
                Text(feature.title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .white : .white.opacity(0.62))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? accent.opacity(0.14) : .white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? accent.opacity(0.65) : .white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.tactile(.card))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ProviderCard: View {
    let provider: LimitsProvider
    let selected: Bool
    let detected: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(provider.name)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .white : .white.opacity(0.65))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? accent : .white.opacity(0.28))
                }
                Text(detected ? "Detected" : "Not detected")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(detected ? accent.opacity(0.9) : .white.opacity(0.4))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? accent.opacity(0.14) : .white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? accent.opacity(0.65) : .white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.tactile(.card))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct HookAppChip: View {
    let app: AIApp
    let selected: Bool
    let detected: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? accent : .white.opacity(0.32))
                Text(app.label)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .white : .white.opacity(0.65))
                    .lineLimit(1)
                if detected {
                    Circle()
                        .fill(accent.opacity(0.85))
                        .frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? accent.opacity(0.14) : .white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? accent.opacity(0.65) : .white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.tactile(.pill))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
