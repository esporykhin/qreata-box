import SwiftUI

/// First-run permissions screen (Tella layout, our flat light palette — see
/// `OnboardingViewModel.shouldShowOnboarding` for the state machine deciding when this
/// replaces the recorder screen). App icon top-center, headline, then three vertical
/// cards — one per onboarding permission — each showing a live granted/not-granted state
/// that updates as `LauncherView` polls/refreshes `viewModel` on a timer and on
/// `NSApplication.didBecomeActiveNotification`. Tapping a not-yet-granted card triggers
/// the real system request (camera/mic → TCC prompt; screen recording → the one-time
/// system prompt, after which only the System Settings deep link works — both paths are
/// exercised by `OnboardingViewModel.request(_:)`/`.openSettings(for:)`).
struct PermissionsOnboardingView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Spacer(minLength: 28)

                appIcon

                Text(QreataL10n.tr("permissions.title"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.Launcher.textPrimary)
                    .padding(.top, 16)

                Text(QreataL10n.tr("permissions.subtitle"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .padding(.top, 4)
                    .padding(.horizontal, 32)
                    .multilineTextAlignment(.center)

                VStack(spacing: 10) {
                    ForEach(Self.cards, id: \.kind) { card in
                        PermissionCard(
                            icon: card.icon,
                            title: card.title,
                            subtitle: card.subtitle,
                            state: viewModel.states[card.kind] ?? .notDetermined
                        ) {
                            handleTap(on: card.kind)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)

                Spacer(minLength: 20)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .frame(width: 32, height: 32)
                    .background(Theme.Launcher.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(14)
            .help(QreataL10n.tr("launcher.close"))
            .accessibilityLabel(QreataL10n.tr("launcher.close"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand(perform: onClose)
    }

    private var appIcon: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Theme.Launcher.accent)
            .frame(width: 64, height: 64)
            .overlay(
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
            )
    }

    /// Camera/microphone go through the real TCC `requestAccess` prompt. Screen recording
    /// has no equivalent async grant callback on macOS — `CGRequestScreenCaptureAccess()`
    /// shows the system prompt at most once per app install; every subsequent tap opens
    /// System Settings directly instead so the card is never a dead end.
    private func handleTap(on kind: PermissionKind) {
        switch kind {
        case .camera, .microphone:
            Task { await viewModel.request(kind) }
        case .screen:
            if viewModel.states[.screen] == .notDetermined {
                Task {
                    await viewModel.request(.screen)
                    viewModel.openSettings(for: .screen)
                }
            } else {
                viewModel.openSettings(for: .screen)
            }
        case .accessibility:
            viewModel.openSettings(for: .accessibility)
        }
    }

    private struct CardSpec {
        let kind: PermissionKind
        let icon: String
        let title: String
        let subtitle: String
    }

    private static let cards: [CardSpec] = [
        CardSpec(kind: .camera, icon: "video.fill",
                  title: QreataL10n.tr("launcher.camera"), subtitle: QreataL10n.tr("permissions.cameraReason")),
        CardSpec(kind: .microphone, icon: "mic.fill",
                  title: QreataL10n.tr("launcher.microphone"), subtitle: QreataL10n.tr("permissions.microphoneReason")),
        CardSpec(kind: .screen, icon: "rectangle.on.rectangle",
                  title: QreataL10n.tr("permissions.screen"), subtitle: QreataL10n.tr("permissions.screenReason"))
    ]
}

/// One permission row on the onboarding screen — leading icon in a soft accent tile,
/// title + subtitle, trailing state: a filled green checkmark once granted, a chevron
/// (tap to request/open settings) otherwise.
private struct PermissionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let state: PermissionState
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.Launcher.accentSoft)
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.Launcher.accent)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.Launcher.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.Launcher.textMuted)
                }

                Spacer(minLength: 8)

                trailing
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Theme.Launcher.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isHovering && state != .granted ? Theme.Launcher.accent.opacity(0.4) : Theme.Launcher.line,
                                  lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(state == .granted)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var trailing: some View {
        if state == .granted {
            ZStack {
                Circle()
                    .fill(Theme.Launcher.success)
                    .frame(width: 22, height: 22)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        } else {
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Launcher.textMuted)
        }
    }
}
