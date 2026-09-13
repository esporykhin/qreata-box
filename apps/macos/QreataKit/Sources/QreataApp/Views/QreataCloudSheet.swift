import AppKit
import SwiftUI

struct QreataCloudSheet: View {
    var file: URL? = nil
    var prepare: (() async throws -> URL)? = nil
    var automaticallyUpload = false
    var embedded = false
    @StateObject private var cloud = QreataCloud()
    @State private var email = ""
    @State private var password = ""
    @State private var task: Task<Void, Never>?
    @State private var copied = false
    @State private var preparing = false
    @State private var preparationError = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Qreata Cloud").font(.title2.bold())
            if let file { Text(file.lastPathComponent).lineLimit(2).foregroundStyle(.secondary) }
            if cloud.signedIn {
                if (file != nil || prepare != nil) && !preparing && !cloud.busy && cloud.link == nil {
                    Text(QreataL10n.tr("cloud.explanation")).font(.callout)
                    Button(QreataL10n.tr("cloud.uploadShare")) { beginUpload() }
                        .buttonStyle(.qreataPrimary).disabled(cloud.busy || preparing || cloud.link != nil)
                } else if embedded {
                    Text(QreataL10n.tr("cloud.connected"))
                }
                if preparing {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(QreataL10n.tr("cloud.preparing")).font(.system(size: 14, weight: .medium))
                        ProgressView().progressViewStyle(.linear)
                    }.padding(.vertical, 16)
                }
                if cloud.busy { ProgressView(value: cloud.progress).tint(Theme.accent) }
                if let link = cloud.link {
                    Text(link.absoluteString)
                        .font(.system(size: 13)).textSelection(.enabled)
                        .lineLimit(2).padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.Light.sunken, in: RoundedRectangle(cornerRadius: 10))
                    Button(QreataL10n.tr(copied ? "export.linkCopied" : "cloud.copyLink")) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link.absoluteString, forType: .string); copied = true
                    }
                    .buttonStyle(.qreataPrimary)
                    Link(QreataL10n.tr("export.open"), destination: link)
                        .buttonStyle(.qreataSecondary)
                }
                if embedded {
                Button(QreataL10n.tr("cloud.signOut")) { task = Task { await cloud.signOut() } }.disabled(cloud.busy || preparing)
                    .buttonStyle(.qreataSecondary)
                }
            } else {
                TextField("Email", text: $email).textContentType(.username)
                SecureField(QreataL10n.tr("cloud.password"), text: $password).textContentType(.password)
                Button(QreataL10n.tr("cloud.signIn")) {
                    task = Task {
                        await cloud.signIn(email: email, password: password)
                        password = ""
                        if automaticallyUpload && cloud.signedIn { beginUpload() }
                    }
                }
                    .buttonStyle(.qreataPrimary).disabled(cloud.busy || email.isEmpty || password.isEmpty)
                Link(QreataL10n.tr("cloud.createAccount"), destination: QreataCloud.origin.appendingPathComponent("account"))
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.Light.textSecondary)
            }
            if !preparing && cloud.status != "Signed in." && !cloud.status.isEmpty {
                Text(cloud.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !preparationError.isEmpty { Text(preparationError).foregroundStyle(.red) }
            if embedded {
                Link(QreataL10n.tr("cloud.storage"), destination: QreataCloud.origin.appendingPathComponent("account/billing"))
                    .buttonStyle(.qreataSecondary)
            }
            HStack {
                if cloud.busy || preparing { Button(QreataL10n.tr("settings.cancel")) { task?.cancel() }.buttonStyle(.qreataSecondary) }
                Spacer()
                if !embedded && !cloud.busy && !preparing { Button(QreataL10n.tr("export.close")) { dismiss() }.buttonStyle(.qreataSecondary) }
            }
        }
        .textFieldStyle(.roundedBorder).padding(28).frame(width: 420)
        .interactiveDismissDisabled(cloud.busy || preparing)
        .onAppear { if automaticallyUpload && cloud.signedIn { beginUpload() } }
        .onDisappear { task?.cancel(); password = "" }
    }

    private func beginUpload() {
        guard !preparing, !cloud.busy else { return }
        task = Task {
            var temporaryFile: URL?
            defer {
                preparing = false
                if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
            }
            do {
                preparationError = ""
                var output = file
                if let prepare {
                    preparing = true
                    let prepared = try await prepare()
                    temporaryFile = prepared
                    output = prepared
                    preparing = false
                }
                try Task.checkCancellation()
                if let output { await cloud.uploadAndShare(output) }
            } catch {
                preparationError = error.localizedDescription
            }
        }
    }
}
