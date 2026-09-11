import AppKit
import SwiftUI

struct QreataCloudSheet: View {
    let file: URL
    @StateObject private var cloud = QreataCloud()
    @State private var email = ""
    @State private var password = ""
    @State private var task: Task<Void, Never>?
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Qreata Cloud").font(.title2.bold())
            Text(file.lastPathComponent).lineLimit(2).foregroundStyle(.secondary)
            if cloud.signedIn {
                Text(QreataL10n.tr("cloud.explanation")).font(.callout)
                Button(QreataL10n.tr("cloud.uploadShare")) { task = Task { await cloud.uploadAndShare(file) } }
                    .buttonStyle(.qreataPrimary).disabled(cloud.busy || cloud.link != nil)
                if cloud.busy { ProgressView(value: cloud.progress) }
                if let link = cloud.link {
                    Button(QreataL10n.tr(copied ? "export.linkCopied" : "cloud.copyLink")) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link.absoluteString, forType: .string); copied = true
                    }
                    Link(QreataL10n.tr("export.open"), destination: link)
                }
                Button(QreataL10n.tr("cloud.signOut")) { task = Task { await cloud.signOut() } }.disabled(cloud.busy)
            } else {
                TextField("Email", text: $email).textContentType(.username)
                SecureField(QreataL10n.tr("cloud.password"), text: $password).textContentType(.password)
                Button(QreataL10n.tr("cloud.signIn")) { task = Task { await cloud.signIn(email: email, password: password); password = "" } }
                    .buttonStyle(.qreataPrimary).disabled(cloud.busy || email.isEmpty || password.isEmpty)
                Link(QreataL10n.tr("cloud.createAccount"), destination: QreataCloud.origin.appendingPathComponent("account"))
            }
            Text(cloud.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Link(QreataL10n.tr("cloud.storage"), destination: QreataCloud.origin.appendingPathComponent("account"))
            HStack {
                if cloud.busy { Button(QreataL10n.tr("settings.cancel")) { task?.cancel() } }
                Spacer()
                Button(QreataL10n.tr("export.close")) { dismiss() }.disabled(cloud.busy)
            }
        }
        .textFieldStyle(.roundedBorder).padding(24).frame(width: 420)
        .interactiveDismissDisabled(cloud.busy)
        .onDisappear { task?.cancel(); password = "" }
    }
}
