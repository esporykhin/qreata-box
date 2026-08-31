import AppKit
import EditModel
import Recorder
import SwiftUI

/// Compact recorder launcher. A bounded live preview reacts immediately to camera-bubble
/// shape, size, and background choices; recording and device controls stay in a predictable
/// bottom dock instead of floating over an oversized full-window camera image.
struct TellaLauncherView: View {
    private static let backgroundColors = ["#191919", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]

    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var selfPreview: SelfPreviewController
    let onClose: () -> Void

    @State private var cameras: [CaptureDevice] = []
    @State private var microphones: [CaptureDevice] = []
    @State private var sourceCatalog = CaptureSourceCatalog(displays: [], windows: [], applications: [])
    @State private var capturePickerMode: CapturePickerMode = .display
    @State private var areaPreset: CaptureAreaPreset = .center80
    @State private var openBottomMenu: LauncherSettingsSection?
    @State private var showAdvancedMenu = false
    @State private var countdownRemaining: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var preflightReport: RecordingPreflightReport?
    @State private var activePreflightReport: ActivePreflightReport?
    @State private var isActivePreflightRunning = false
    let onShowLibrary: () -> Void

    var body: some View {
        ZStack {
            Color(hex: "#151517")

            VStack(spacing: 8) {
                topBar
                previewStage
                selfViewControls
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, LauncherWindowLayout.contentHorizontalInset)
            .padding(.vertical, LauncherWindowLayout.contentVerticalInset)
            .frame(width: LauncherWindowLayout.contentSize.width,
                   height: LauncherWindowLayout.contentSize.height)

            if let section = openBottomMenu {
                bottomMenuOverlay(for: section)
            }

            if showAdvancedMenu {
                advancedMenuOverlay
            }

            if let countdownRemaining {
                countdownOverlay(remaining: countdownRemaining)
            }

            if let preflightReport {
                preflightOverlay(preflightReport)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            cameras = DeviceCatalog.cameras()
            microphones = DeviceCatalog.microphones()
            syncPickerModeWithCurrentTarget()
            selfPreview.setEffect(viewModel.cameraBackground)
            Task { await loadCaptureSources() }
        }
        .onChange(of: viewModel.cameraBackground) { _, newValue in
            selfPreview.setEffect(newValue)
        }
        .onChange(of: viewModel.phase) { _, _ in
            cancelCountdown()
        }
        .onChange(of: viewModel.captureTarget) { _, _ in
            syncPickerModeWithCurrentTarget()
            preflightReport = nil
            activePreflightReport = nil
        }
        .onExitCommand(perform: handleExitCommand)
    }

    // MARK: - Reactive camera preview

    private var previewSize: CGSize {
        LauncherWindowLayout.previewSize(shape: viewModel.launcherShape, size: viewModel.launcherSize)
    }

    private var previewStage: some View {
        ZStack {
            previewBackdrop

            previewContent
                .frame(width: previewSize.width, height: previewSize.height)
                .clipShape(previewShape)
                .overlay(previewShape.stroke(Color.white.opacity(0.72), lineWidth: 2))
                .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
                .animation(.easeInOut(duration: 0.18), value: viewModel.launcherShape)
                .animation(.easeInOut(duration: 0.18), value: viewModel.launcherSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(height: LauncherWindowLayout.previewStageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var previewBackdrop: some View {
        if let frame = selfPreview.compositedFrame {
            Image(decorative: frame, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .blur(radius: 16)
                .scaleEffect(1.12)
                .overlay(Color.black.opacity(0.46))
        } else {
            Color(hex: "#242428")
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        if !viewModel.cameraEnabled {
            Color(hex: "#242428")
                .overlay(placeholderIcon("video.slash", label: QreataL10n.tr("launcher.cameraOff")))
        } else if !viewModel.cameraPreviewEnabled {
            Color(hex: "#242428")
                .overlay {
                    Button(QreataL10n.tr("launcher.enablePreview")) {
                        viewModel.cameraPreviewEnabled = true
                    }
                    .buttonStyle(.launcherSecondary)
                }
        } else if selfPreview.authorization == .denied {
            Color(hex: "#242428")
                .overlay(placeholderIcon("video.slash", label: QreataL10n.tr("launcher.noAccess")))
        } else if let frame = selfPreview.compositedFrame {
            Image(decorative: frame, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color(hex: "#242428")
                .overlay(ProgressView().controlSize(.small).tint(.white))
        }
    }

    private var previewShape: AnyShape {
        switch viewModel.launcherShape {
        case .circle:
            AnyShape(Circle())
        case .square:
            AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        case .rectangle:
            AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func placeholderIcon(_ systemName: String, label: String?) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.35))
            if let label {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            closeLauncherButton
            VStack(alignment: .leading, spacing: 1) {
                Text("Qreata")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(statusText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            advancedMenuButton
        }
        .frame(height: 34)
    }

    private var closeLauncherButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.30))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(QreataL10n.tr("launcher.close"))
        .accessibilityLabel(QreataL10n.tr("launcher.close"))
    }

    private var statusText: String {
        switch viewModel.phase {
        case .idle:
            if viewModel.replaceTakePreparation != nil {
                QreataL10n.tr("launcher.readyToReplaceTake")
            } else if viewModel.appendTargetProjectURL != nil {
                QreataL10n.tr("launcher.readyToAddClip")
            } else {
                QreataL10n.tr("launcher.ready")
            }
        case .preparing: QreataL10n.tr("launcher.preparing")
        case .recording: QreataL10n.tr("launcher.recording")
        case .error: QreataL10n.tr("launcher.error")
        }
    }

    private var advancedMenuButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                openBottomMenu = nil
                showAdvancedMenu.toggle()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.28))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(QreataL10n.tr("launcher.advancedSettings"))
        .accessibilityLabel(QreataL10n.tr("launcher.advancedSettings"))
    }

    // MARK: - Self-view shape/size controls

    /// These controls configure the recording-time camera bubble and the editor's initial
    /// camera layer. They deliberately do not affect the launcher window's dimensions.
    private var selfViewControls: some View {
        VStack(spacing: 8) {
            labeledSegmentedRow(title: QreataL10n.tr("launcher.shape"),
                                items: LauncherSelfViewShape.allCases.map { (value: $0, label: $0.label) },
                                selection: viewModel.launcherShape) { viewModel.launcherShape = $0 }
            labeledSegmentedRow(title: QreataL10n.tr("effects.size"),
                                items: LauncherSelfViewSize.allCases.map { (value: $0, label: $0.label) },
                                selection: viewModel.launcherSize) { viewModel.launcherSize = $0 }
        }
        .padding(LauncherWindowLayout.selfViewPanelPadding)
        .background(Color.black.opacity(0.30))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func labeledSegmentedRow<Value: Hashable>(title: String,
                                                       items: [(value: Value, label: String)],
                                                       selection: Value,
                                                       onSelect: @escaping (Value) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.74))
            selfViewChipRow(items: items, selection: selection, onSelect: onSelect)
        }
    }

    private func selfViewChipRow<Value: Hashable>(items: [(value: Value, label: String)],
                                                    selection: Value,
                                                    onSelect: @escaping (Value) -> Void) -> some View {
        let availableWidth = LauncherWindowLayout.contentWidth
            - LauncherWindowLayout.selfViewPanelPadding * 2
        let itemWidth = LauncherWindowLayout.equalItemWidth(
            totalWidth: availableWidth,
            itemCount: items.count,
            spacing: LauncherWindowLayout.controlSpacing
        )

        return HStack(spacing: LauncherWindowLayout.controlSpacing) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    onSelect(item.value)
                } label: {
                    Text(item.label)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.white)
                        .frame(width: itemWidth, height: 26)
                        .background(selected ? Color.white.opacity(0.32) : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 26)
    }

    // MARK: - Record button

    private var recordButton: some View {
        Button {
            Task { await refreshPreflight() }
        } label: {
            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 46, height: 46)
                Circle()
                    .fill(Theme.Launcher.accent)
                    .frame(width: 38, height: 38)
                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
        .keyboardShortcut(.defaultAction)
        .help(isPreparing ? QreataL10n.tr("launcher.preparing") : QreataL10n.tr("launcher.record"))
        .accessibilityLabel(isPreparing ? QreataL10n.tr("launcher.preparing") : QreataL10n.tr("launcher.record"))
    }

    // MARK: - Recording preflight

    private func refreshPreflight() async {
        guard !isActivePreflightRunning else { return }
        if PermissionsServiceLive().state(of: .screen) == .granted,
           let refreshed = try? await CaptureSourceCatalog.loadFromSystem() {
            sourceCatalog = refreshed
        }
        let permissions = PermissionsServiceLive()
        let report = RecordingPreflightEvaluator.evaluate(
            configuration: viewModel.currentRecordingConfiguration,
            destination: viewModel.projectsDirectory,
            catalog: sourceCatalog,
            permissionState: { permissions.state(of: $0) },
            ownApplicationBundleIdentifier: Bundle.main.bundleIdentifier,
            includeFocusReminder: AppSettings().focusReminderEnabled
        )
        preflightReport = nil
        activePreflightReport = nil
        guard report.canRecord else {
            preflightReport = report
            return
        }

        if viewModel.hasFreshActivePreflightApproval() {
            beginRecordingWithCountdown()
            return
        }

        isActivePreflightRunning = true
        let restorePreview = viewModel.cameraPreviewEnabled && viewModel.cameraEnabled
        if restorePreview { selfPreview.releaseForRecording() }
        let activeReport = await ActiveRecordingPreflightLive.run(
            configuration: viewModel.currentRecordingConfiguration,
            cameraID: viewModel.selectedCameraID,
            micID: viewModel.selectedMicID
        )
        if restorePreview {
            selfPreview.start(deviceID: viewModel.selectedCameraID, phase: viewModel.phase)
        }
        isActivePreflightRunning = false
        if activeReport.canRecord {
            viewModel.rememberActivePreflightApproval()
            beginRecordingWithCountdown()
        } else {
            activePreflightReport = activeReport
            preflightReport = report
        }
    }

    private func preflightOverlay(_ report: RecordingPreflightReport) -> some View {
        ZStack {
            Color.black.opacity(0.56)
                .ignoresSafeArea()
                .onTapGesture { preflightReport = nil }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(QreataL10n.tr("preflight.actionRequired"))
                        .font(.system(size: 17, weight: .bold))
                    Spacer()
                    Button { preflightReport = nil } label: {
                        Image(systemName: "xmark")
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .pointingCursor()
                }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(report.items.filter { $0.status != .ready }) { item in
                            preflightRow(item)
                        }
                        activePreflightSection
                    }
                }
                .frame(maxHeight: 280)

                HStack(spacing: 8) {
                    Button(QreataL10n.tr("preflight.retry")) {
                        Task { await refreshPreflight() }
                    }
                    .buttonStyle(.qreataSecondary)
                    .disabled(isActivePreflightRunning)
                    Spacer()
                    Button(QreataL10n.tr("launcher.record")) {
                        preflightReport = nil
                        beginRecordingWithCountdown()
                    }
                    .buttonStyle(.qreataPrimary)
                    .disabled(!report.canRecord || isActivePreflightRunning
                              || activePreflightReport?.canRecord != true)
                }
            }
            .foregroundStyle(Theme.Light.textPrimary)
            .padding(16)
            .frame(width: 330)
            .background(Theme.Light.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.Light.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var activePreflightSection: some View {
        if isActivePreflightRunning {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(QreataL10n.tr("preflight.liveTitle"))
                        .font(.system(size: 12, weight: .semibold))
                    Text(QreataL10n.tr("preflight.liveRunning"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.Light.textMuted)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .background(Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if let activePreflightReport {
            ForEach(activePreflightReport.items.filter { $0.status != .ready }) { item in
                HStack(spacing: 10) {
                    Image(systemName: activePreflightIcon(item.status))
                        .foregroundStyle(activePreflightColor(item.status))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activePreflightTitle(item.track))
                            .font(.system(size: 12, weight: .semibold))
                        Text(activePreflightDetail(item))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.Light.textMuted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 48)
                .background(Theme.Light.background)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func activePreflightTitle(_ track: CaptureTrack) -> String {
        switch track {
        case .screen: QreataL10n.tr("preflight.liveScreen")
        case .camera: QreataL10n.tr("preflight.liveCamera")
        case .microphone: QreataL10n.tr("preflight.liveMicrophone")
        case .systemAudio: QreataL10n.tr("preflight.liveSystemAudio")
        }
    }

    private func activePreflightDetail(_ item: ActivePreflightItem) -> String {
        switch item.status {
        case .ready: QreataL10n.tr("preflight.liveReceiving")
        case .warning: QreataL10n.tr("preflight.liveSilentSystemAudio")
        case .blocked: QreataL10n.tr("preflight.liveNoData")
        }
    }

    private func activePreflightIcon(_ status: ActivePreflightStatus) -> String {
        switch status {
        case .ready: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .blocked: "xmark.circle.fill"
        }
    }

    private func activePreflightColor(_ status: ActivePreflightStatus) -> Color {
        switch status {
        case .ready: Color(hex: "#16A34A")
        case .warning: Color(hex: "#D97706")
        case .blocked: Color(hex: "#DC2626")
        }
    }

    private func preflightRow(_ item: RecordingPreflightItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: preflightIcon(item.status))
                .foregroundStyle(preflightColor(item.status))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(preflightTitle(item.check))
                    .font(.system(size: 12, weight: .semibold))
                Text(preflightDetail(item))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.Light.textMuted)
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            if item.status == .blocked, let permission = item.permission {
                Button(QreataL10n.tr("preflight.allow")) {
                    Task {
                        _ = await PermissionsServiceLive().request(permission)
                        await refreshPreflight()
                    }
                }
                .buttonStyle(.qreataSecondary)
                .fixedSize()
            } else if item.check == .focusMode {
                VStack(alignment: .trailing, spacing: 4) {
                    Button(QreataL10n.tr("preflight.openFocus"), action: openFocusSettings)
                        .buttonStyle(.qreataSecondary)
                    Button(QreataL10n.tr("preflight.disableFocusReminder")) {
                        AppSettings().focusReminderEnabled = false
                        Task { await refreshPreflight() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.Light.textMuted)
                    .pointingCursor()
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 48)
        .background(Theme.Light.background)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func preflightTitle(_ check: RecordingPreflightCheck) -> String {
        switch check {
        case .screenPermission: QreataL10n.tr("preflight.screen")
        case .cameraPermission: QreataL10n.tr("launcher.camera")
        case .microphonePermission: QreataL10n.tr("launcher.microphone")
        case .captureSource: QreataL10n.tr("preflight.source")
        case .diskSpace: QreataL10n.tr("preflight.disk")
        case .focusMode: QreataL10n.tr("preflight.focus")
        }
    }

    private func preflightDetail(_ item: RecordingPreflightItem) -> String {
        if let sourceError = item.sourceError { return CaptureTargetErrorMessage.text(sourceError) }
        if item.check == .diskSpace {
            if let bytes = item.disk?.freeBytes {
                return QreataL10n.format("preflight.diskFree", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            return QreataL10n.tr("preflight.diskUnknown")
        }
        if item.check == .focusMode { return QreataL10n.tr("preflight.focusHint") }
        switch item.status {
        case .ready: return QreataL10n.tr("preflight.ready")
        case .warning: return QreataL10n.tr("preflight.warning")
        case .blocked: return QreataL10n.tr("preflight.permissionMissing")
        }
    }

    private func preflightIcon(_ status: RecordingPreflightStatus) -> String {
        switch status {
        case .ready: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .blocked: "xmark.circle.fill"
        }
    }

    private func preflightColor(_ status: RecordingPreflightStatus) -> Color {
        switch status {
        case .ready: Color(hex: "#16A34A")
        case .warning: Color(hex: "#D97706")
        case .blocked: Theme.Light.danger
        }
    }

    private func openFocusSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    private var isPreparing: Bool {
        if case .preparing = viewModel.phase { return true }
        return false
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(spacing: LauncherWindowLayout.bottomControlSpacing) {
            bottomBarItem(for: .microphone,
                          icon: viewModel.micEnabled ? "mic.fill" : "mic.slash.fill",
                          title: QreataL10n.tr("launcher.microphone"),
                          detail: microphoneChipTitle)
            bottomBarItem(for: .camera,
                          icon: viewModel.cameraEnabled ? "video.fill" : "video.slash.fill",
                          title: QreataL10n.tr("launcher.camera"),
                          detail: cameraChipTitle)
            bottomBarItem(for: .screen,
                          icon: "display",
                          title: QreataL10n.tr("launcher.screen"),
                          detail: screenChipTitle)
            bottomBarItem(for: .background,
                          icon: "person.crop.rectangle",
                          title: QreataL10n.tr("launcher.background"),
                          detail: backgroundChipTitle)
            Spacer(minLength: 4)
            recordButton
        }
        .frame(height: 48)
    }

    private func bottomBarItem(for section: LauncherSettingsSection,
                               icon: String,
                               title: String,
                               detail: String) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                showAdvancedMenu = false
                openBottomMenu = (openBottomMenu == section) ? nil : section
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(width: 54, height: 42)
            .background(openBottomMenu == section ? Color.white.opacity(0.25) : Color.white.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(detail.isEmpty ? title : "\(title): \(detail)")
    }

    private var microphoneChipTitle: String {
            guard viewModel.micEnabled else { return QreataL10n.tr("launcher.offLower") }
        guard let selected = microphones.first(where: { $0.id == viewModel.selectedMicID }) ?? microphones.first else {
            return ""
        }
        return selected.name
    }

    private var cameraChipTitle: String {
        guard viewModel.cameraEnabled else { return QreataL10n.tr("launcher.cameraOffShort") }
        guard let selected = cameras.first(where: { $0.id == viewModel.selectedCameraID }) ?? cameras.first else {
            return QreataL10n.tr("launcher.hdCamera")
        }
        return selected.name
    }

    private var screenChipTitle: String {
        guard let target = viewModel.captureTarget else { return QreataL10n.tr("launcher.offLower") }
        switch target {
        case let .display(display): return display.displayName ?? QreataL10n.tr("launcher.captureDisplay")
        case let .window(window): return window.title ?? window.owningApplicationBundleIdentifier
        case let .application(application): return application.applicationName ?? application.bundleIdentifier
        case .area: return QreataL10n.tr("launcher.captureArea")
        }
    }

    private var backgroundChipTitle: String {
        switch viewModel.cameraBackground {
        case nil: QreataL10n.tr("launcher.noReplacement")
        case .blur: QreataL10n.tr("launcher.blur")
        case .color: QreataL10n.tr("launcher.color")
        }
    }

    // MARK: - Bottom-bar flat menus (in-app, never NSMenu)

    @ViewBuilder
    private func bottomMenuOverlay(for section: LauncherSettingsSection) -> some View {
        FlatMenuOverlay(onDismiss: { openBottomMenu = nil }) {
            switch section {
            case .microphone: microphoneMenuContent
            case .camera: cameraMenuContent
            case .screen: screenMenuContent
            case .background: backgroundMenuContent
            }
        }
    }

    private var microphoneMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            OverlayHeader(title: QreataL10n.tr("launcher.microphone"), onDismiss: { openBottomMenu = nil })
            AccordionSwitchRow(title: QreataL10n.tr("launcher.microphone"), isOn: $viewModel.micEnabled)
            if !microphones.isEmpty {
                AccordionDivider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(microphones) { device in
                            AccordionRow(title: device.name, selected: device.id == viewModel.selectedMicID) {
                                viewModel.selectedMicID = device.id
                                openBottomMenu = nil
                            }
                        }
                    }
                }
                .frame(height: LauncherWindowLayout.deviceListHeight(itemCount: microphones.count))
            }
        }
    }

    private var cameraMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            OverlayHeader(title: QreataL10n.tr("launcher.camera"), onDismiss: { openBottomMenu = nil })
            AccordionSwitchRow(title: QreataL10n.tr("launcher.camera"), isOn: $viewModel.cameraEnabled)
            AccordionSwitchRow(title: QreataL10n.tr("launcher.preview"), isOn: $viewModel.cameraPreviewEnabled)
            if !cameras.isEmpty {
                AccordionDivider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(cameras) { device in
                            AccordionRow(title: device.name, selected: device.id == viewModel.selectedCameraID) {
                                viewModel.selectedCameraID = device.id
                                openBottomMenu = nil
                            }
                        }
                    }
                }
                .frame(height: LauncherWindowLayout.deviceListHeight(itemCount: cameras.count))
            }
        }
    }

    private var screenMenuContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            OverlayHeader(title: QreataL10n.tr("launcher.screen"), onDismiss: { openBottomMenu = nil })
            InlineSegmentedRow(items: CapturePickerMode.allCases.map { (value: $0, label: $0.label) },
                               selection: capturePickerMode) { mode in
                capturePickerMode = mode
            }
            if sourceCatalog.displays.isEmpty {
                Text(QreataL10n.tr("launcher.noDisplays"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
            } else {
                captureSourcePicker
            }
        }
    }

    @ViewBuilder
    private var captureSourcePicker: some View {
        switch capturePickerMode {
        case .display:
            sourceRows(sourceCatalog.displays, id: \.displayID) { display in
                AccordionRow(title: display.displayName, selected: isSelectedDisplay(display.displayID)) {
                    viewModel.captureTarget = .display(CaptureDisplayTarget(displayID: display.displayID,
                                                                            displayName: display.displayName))
                    openBottomMenu = nil
                }
            }
        case .window:
            let windows = sourceCatalog.windows.filter { isAllowed($0) }
            sourceRows(windows, id: \.windowID) { window in
                AccordionRow(title: window.title ?? window.owningApplicationBundleIdentifier,
                             selected: isSelectedWindow(window)) {
                    viewModel.captureTarget = .window(CaptureWindowTarget(windowID: window.windowID,
                        owningApplicationBundleIdentifier: window.owningApplicationBundleIdentifier, title: window.title))
                    openBottomMenu = nil
                }
            }
        case .application:
            let applications = sourceCatalog.applications.filter { isAllowed($0) && $0.captureDisplayID != nil }
            VStack(alignment: .leading, spacing: 3) {
                sourceRows(applications, id: \.bundleIdentifier) { application in
                    AccordionRow(title: application.applicationName, selected: isSelectedApplication(application)) {
                        viewModel.captureTarget = .application(CaptureApplicationTarget(
                            bundleIdentifier: application.bundleIdentifier, applicationName: application.applicationName))
                        openBottomMenu = nil
                    }
                }
                Text(QreataL10n.tr("launcher.appSingleDisplayHint"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .padding(.horizontal, 8)
            }
        case .area:
            VStack(alignment: .leading, spacing: 5) {
                Text(QreataL10n.tr("launcher.areaPreset"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .padding(.horizontal, 8)
                InlineSegmentedRow(items: CaptureAreaPreset.allCases.map { (value: $0, label: $0.label) },
                                   selection: areaPreset) { preset in
                    areaPreset = preset
                    if case let .area(target) = viewModel.captureTarget {
                        viewModel.captureTarget = .area(CaptureAreaTarget(displayID: target.displayID,
                                                                           normalizedRect: preset.normalizedRect))
                    }
                }
                sourceRows(sourceCatalog.displays, id: \.displayID) { display in
                    AccordionRow(title: display.displayName, selected: isSelectedArea(display.displayID)) {
                        viewModel.captureTarget = .area(CaptureAreaTarget(displayID: display.displayID,
                                                                            normalizedRect: areaPreset.normalizedRect))
                        openBottomMenu = nil
                    }
                }
            }
        }
    }

    private func sourceRows<Item, ID: Hashable, Content: View>(_ items: [Item], id: KeyPath<Item, ID>,
                                                                 @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(items, id: id, content: content)
            }
        }
        .frame(height: LauncherWindowLayout.deviceListHeight(itemCount: items.count))
    }

    private func isSelectedDisplay(_ id: UInt32) -> Bool {
        if case let .display(target) = viewModel.captureTarget { return target.displayID == id }
        return false
    }
    private func isSelectedArea(_ id: UInt32) -> Bool {
        if case let .area(target) = viewModel.captureTarget { return target.displayID == id }
        return false
    }
    private func isSelectedWindow(_ window: CaptureWindowSource) -> Bool {
        if case let .window(target) = viewModel.captureTarget {
            return target.windowID == window.windowID && target.owningApplicationBundleIdentifier == window.owningApplicationBundleIdentifier
        }
        return false
    }
    private func isSelectedApplication(_ application: CaptureApplicationSource) -> Bool {
        if case let .application(target) = viewModel.captureTarget { return target.bundleIdentifier == application.bundleIdentifier }
        return false
    }
    private func isAllowed(_ window: CaptureWindowSource) -> Bool {
        !viewModel.capturePrivacyPolicy.excludes(window: window) &&
            window.owningApplicationBundleIdentifier != Bundle.main.bundleIdentifier
    }
    private func isAllowed(_ application: CaptureApplicationSource) -> Bool {
        !viewModel.capturePrivacyPolicy.excludes(applicationBundleIdentifier: application.bundleIdentifier) &&
            application.bundleIdentifier != Bundle.main.bundleIdentifier
    }

    private var backgroundMenuContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            OverlayHeader(title: QreataL10n.tr("launcher.cameraBackground"), onDismiss: { openBottomMenu = nil })
            AccordionRow(title: QreataL10n.tr("launcher.noReplacement"), selected: viewModel.cameraBackground == nil) {
                viewModel.setCameraBackground(nil)
            }
            AccordionRow(title: QreataL10n.tr("launcher.blur"), selected: isBlurBackground) {
                viewModel.setCameraBackground(.blur(intensity: 0.7))
            }
            AccordionDivider()
            Text(QreataL10n.tr("launcher.color"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.Launcher.textMuted)
                .padding(.horizontal, 8)
            HStack(spacing: 12) {
                ForEach(Self.backgroundColors, id: \.self) { hex in
                    backgroundSwatch(hex)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }

    private var isBlurBackground: Bool {
        if case .blur = viewModel.cameraBackground { return true }
        return false
    }

    private func backgroundSwatch(_ hex: String) -> some View {
        let selected: Bool = {
            if case .color(let current) = viewModel.cameraBackground {
                return current.caseInsensitiveCompare(hex) == .orderedSame
            }
            return false
        }()

        return Button {
            viewModel.setCameraBackground(.color(hex: hex))
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 30, height: 30)
                .overlay(
                    Circle().stroke(selected ? Theme.Launcher.accent : Theme.Launcher.line,
                                    lineWidth: selected ? 3 : 1)
                )
        }
        .buttonStyle(.plain)
        .help(hex)
    }

    // MARK: - Advanced ("…") menu: quality only
    //
    // Camera background (Фон камеры) and cursor (Курсор) used to live here too, duplicating
    // the editor's own "Камера"/"Курсор" panels (`CameraSection`, `CursorSection`) — direct
    // user feedback: "у нас странное дублирование происходит которое ни к чему". Removed;
    // those stay editor-only, authoritative after recording. Quality stays — it's the ONLY
    // place in the app it's configurable (checked: not duplicated in the editor or export).
    // Self-view shape/size moved OUT of this menu entirely into always-visible chips
    // (`selfViewControls`) — same feedback: the old "…" panel couldn't be closed or shrunk,
    // so nothing load-bearing should hide inside it. This menu itself is still fully
    // closable: outside-tap (`FlatMenuOverlay`'s tap-catcher) AND the explicit × below.

    private var advancedMenuOverlay: some View {
        FlatMenuOverlay(onDismiss: { showAdvancedMenu = false }) {
            VStack(alignment: .leading, spacing: 4) {
                OverlayHeader(title: QreataL10n.tr("launcher.quality"), onDismiss: { showAdvancedMenu = false })
                InlineSegmentedRow(items: QualityPreset.allCases.map { (value: $0, label: presetLabel($0)) },
                                    selection: viewModel.preset) { preset in
                    viewModel.preset = preset
                }

                AccordionDivider()

                HStack {
                    RecordingsMenuButton(viewModel: viewModel, onShowLibrary: onShowLibrary)
                    Spacer()
                    FooterLinkButton(title: QreataL10n.tr("launcher.quit"), help: LauncherView.versionString) {
                        NSApplication.shared.terminate(nil)
                    }
                }
                .frame(height: 24)
            }
        }
    }

    // MARK: - Recording countdown

    /// Reads the configured countdown length fresh on every press (rather than caching it
    /// in `@State`) so a change made in Settings takes effect on the very next recording.
    /// `0` skips the overlay entirely and keeps the pre-countdown start path unchanged.
    private func beginRecordingWithCountdown() {
        let ticks = CountdownPolicy.ticks(forSeconds: AppSettings().countdownSeconds)
        guard let first = ticks.first else {
            Task { await viewModel.startRecording() }
            return
        }
        countdownRemaining = first
        countdownTask = Task {
            for tick in ticks.dropFirst() {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                countdownRemaining = tick
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            countdownRemaining = nil
            await viewModel.startRecording()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownRemaining = nil
    }

    private func countdownOverlay(remaining: Int) -> some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Text("\(remaining)")
                    .font(.system(size: 96, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)

                Button(QreataL10n.tr("settings.cancel"), action: cancelCountdown)
                    .buttonStyle(.launcherSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    // MARK: - Helpers

    private func loadCaptureSources() async {
        guard let resolved = try? await CaptureSourceCatalog.loadFromSystem() else { return }
        sourceCatalog = resolved
        if viewModel.captureTarget == nil,
           let mainID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
           case let .display(target) = try? CaptureTargetResolver.legacyDefault(in: resolved, mainDisplayID: mainID),
           let display = resolved.displays.first(where: { $0.displayID == target.displayID }) {
            viewModel.captureTarget = .display(CaptureDisplayTarget(displayID: display.displayID,
                                                                     displayName: display.displayName))
        }
        syncPickerModeWithCurrentTarget()
    }

    private func syncPickerModeWithCurrentTarget() {
        guard let target = viewModel.captureTarget else { return }
        switch target {
        case .display:
            capturePickerMode = .display
        case .window:
            capturePickerMode = .window
        case .application:
            capturePickerMode = .application
        case .area(let target):
            capturePickerMode = .area
            if let preset = CaptureAreaPreset.allCases.first(where: { $0.normalizedRect == target.normalizedRect }) {
                areaPreset = preset
            }
        }
    }

    private func presetLabel(_ preset: QualityPreset) -> String {
        switch preset {
        case .p720: "720p"
        case .p1080: "1080p"
        case .p4k: "4K"
        case .native: QreataL10n.tr("launcher.native")
        }
    }

    private func handleExitCommand() {
        if countdownRemaining != nil {
            cancelCountdown()
        } else if preflightReport != nil {
            preflightReport = nil
        } else if openBottomMenu != nil {
            openBottomMenu = nil
        } else if showAdvancedMenu {
            showAdvancedMenu = false
        } else {
            onClose()
        }
    }
}

private enum CapturePickerMode: CaseIterable, Hashable {
    case display, window, application, area

    var label: String {
        switch self {
        case .display: QreataL10n.tr("launcher.captureDisplay")
        case .window: QreataL10n.tr("launcher.captureWindow")
        case .application: QreataL10n.tr("launcher.captureApplication")
        case .area: QreataL10n.tr("launcher.captureArea")
        }
    }
}

private extension CaptureAreaPreset {
    var label: String {
        switch self {
        case .center80: QreataL10n.tr("launcher.areaCenter80")
        case .leftHalf: QreataL10n.tr("launcher.areaLeftHalf")
        case .rightHalf: QreataL10n.tr("launcher.areaRightHalf")
        case .topHalf: QreataL10n.tr("launcher.areaTopHalf")
        case .bottomHalf: QreataL10n.tr("launcher.areaBottomHalf")
        }
    }
}

// MARK: - Flat in-app menu chrome

/// A bounded modal card above the full-bleed video. It leaves a visible backdrop for
/// outside-click dismissal, handles Escape, and never extends past launcher bounds.
private struct FlatMenuOverlay<Content: View>: View {
    var onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let maximumSize = LauncherWindowLayout.overlayMaximumSize(in: proxy.size)

            ZStack {
                Color.black.opacity(0.36)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismiss)

                VStack(alignment: .leading, spacing: 4) {
                    content()
                }
                .padding(12)
                .frame(width: maximumSize.width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.Launcher.line, lineWidth: 1)
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

private struct OverlayHeader: View {
    let title: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.Launcher.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.Launcher.textMuted)
                    .frame(width: 28, height: 28)
                    .background(Theme.Launcher.background)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(QreataL10n.tr("launcher.close"))
            .accessibilityLabel(QreataL10n.tr("launcher.close"))
        }
        .frame(height: 28)
    }
}

private struct AccordionDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.Launcher.line)
            .frame(height: 1)
            .padding(.vertical, 2)
    }
}

/// One selectable row inside a flat menu (display/device list) — 30pt tall, 13pt `#191919`
/// label, hover fill `#FFE4EA` at 8pt radius, an accent checkmark on the right when
/// selected. No system control involved at all.
private struct AccordionRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Launcher.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Launcher.accent)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: LauncherWindowLayout.deviceRowHeight)
            .frame(maxWidth: .infinity)
            .background(isHovering ? Theme.Launcher.accentSoft : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// A label + brand switch row inside a flat menu — the switch is the one system control
/// kept as-is (per spec: "NO system controls except the switch, which is already
/// brand-tinted").
private struct AccordionSwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Theme.Launcher.textPrimary)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.Launcher.accent)
        }
        .padding(.horizontal, 8)
        .frame(height: LauncherWindowLayout.deviceRowHeight)
    }
}

/// Inline capsule-segment row (quality presets / camera-background kind) — selected segment
/// gets an accent fill + white text, unselected stays flat. Fully custom, no
/// `.pickerStyle(.segmented)` (which renders system blue).
private struct InlineSegmentedRow<Value: Hashable>: View {
    let items: [(value: Value, label: String)]
    let selection: Value
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    onSelect(item.value)
                } label: {
                    Text(item.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? .white : Theme.Launcher.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(selected ? Theme.Launcher.accent : Theme.Launcher.background)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }
}

/// Footer link ("Мои записи" / "Выход") — a real, readable button with a hover underline.
/// `help` renders as a tooltip (`.help(_:)`) — carries the app version on "Выход".
private struct FooterLinkButton: View {
    let title: String
    var help: String?
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.Launcher.textMuted)
                .underline(isHovering)
                .padding(.horizontal, 6)
                .frame(height: 24)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help ?? "")
    }
}
