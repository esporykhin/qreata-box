import SwiftUI

/// Reusable presentation primitives from the Qreata macOS design system.
/// Screen views compose these pieces and do not invent local chrome.

struct QreataGroupLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.Light.textMuted)
    }
}

struct QreataSettingRow<Control: View>: View {
    let title: String
    var value: String?
    @ViewBuilder let control: Control

    init(_ title: String, value: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.value = value
        self.control = control()
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.row) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary)
                if let value {
                    Text(value)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.Light.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: Theme.Spacing.row)
            control
        }
        .frame(minHeight: 40)
    }
}

struct QreataLabeledSlider: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    init(_ title: String, valueText: String, value: Binding<Double>,
         in range: ClosedRange<Double>, step: Double = 0.01) {
        self.title = title
        self.valueText = valueText
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.Light.textSecondary)
                    .frame(minWidth: 52, alignment: .trailing)
            }
            QreataSlider(value: $value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
    }
}

struct QreataProgressBar: View {
    let title: String
    let progress: Double

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary)
                Spacer()
                Text("\(Int((progress * 100).rounded())) %")
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.Light.textSecondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.Light.controlFill)
                    Capsule().fill(Theme.Light.textPrimary)
                        .frame(width: max(0, proxy.size.width * min(1, max(0, progress))))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int((progress * 100).rounded())) %")
    }
}

struct QreataEmptyState: View {
    let icon: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.row) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Theme.Light.textMuted)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.Light.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button(actionTitle, action: action)
                .buttonStyle(.qreataPrimary)
                .fixedSize()
        }
        .padding(Theme.Spacing.lg)
    }
}

struct QreataPanelHeader: View {
    let title: String
    var count: String?
    var onClose: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)
            if let count {
                Text(count)
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.Light.textMuted)
            }
            Spacer()
            if let onClose {
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(CircularSecondaryButtonStyle(diameter: 32))
                    .help(QreataL10n.tr("editor.closePanel"))
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: 48)
    }
}
