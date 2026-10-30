import SwiftUI

struct UsageMeasurementView: View {
    @ObservedObject var usage: UsageMeasurement
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(QreataL10n.tr("measurement.title")).font(.headline)
            Text(QreataL10n.tr("measurement.description"))
                .font(.system(size: 12)).foregroundStyle(Theme.Light.textMuted)
            if usage.consent == nil {
                HStack {
                    Button(QreataL10n.tr("measurement.allow")) { usage.setConsent(true) }
                    Button(QreataL10n.tr("measurement.decline")) { usage.setConsent(false) }
                }.buttonStyle(.qreataSecondary)
            } else {
                Toggle(QreataL10n.tr("measurement.toggle"), isOn: Binding(
                    get: { usage.consent == true }, set: { usage.setConsent($0) }))
            }
            Link(QreataL10n.tr("measurement.privacy"), destination: URL(string: "https://qreata.cc/privacy")!)
                .font(.system(size: 11))
        }.padding(16)
    }
}

struct UsageMeasurementBanner: View {
    @ObservedObject var usage: UsageMeasurement
    var body: some View {
        if usage.consent == nil {
            UsageMeasurementView(usage: usage)
                .background(Theme.Light.surface)
        }
    }
}
