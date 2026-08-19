import Foundation
import Licensing

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func flagValue(_ name: String, in args: [String]) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

let allArgs = CommandLine.arguments
guard allArgs.count > 1 else {
    fail("Usage: qreata-license <generate-keypair|issue|verify> [options]")
}

let command = allArgs[1]
let rest = Array(allArgs.dropFirst(2))

switch command {
case "generate-keypair":
    let outDirPath = flagValue("--out-dir", in: rest) ?? FileManager.default.currentDirectoryPath
    let outDirURL = URL(fileURLWithPath: outDirPath, isDirectory: true)

    do {
        try FileManager.default.createDirectory(
            at: outDirURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let keypair = LicenseCLICore.generateKeypair()
        let privateKeyURL = outDirURL.appendingPathComponent("qreata-private.key")
        let publicKeyURL = outDirURL.appendingPathComponent("qreata-public.key")

        try keypair.privateKey.write(to: privateKeyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: privateKeyURL.path)

        try keypair.publicKey.write(to: publicKeyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: publicKeyURL.path)

        print("Private key: \(privateKeyURL.path)")
        print("Public key: \(publicKeyURL.path)")
    } catch {
        fail("Failed to generate keypair: \(error)")
    }

case "issue":
    guard let email = flagValue("--email", in: rest) else {
        fail("Usage: qreata-license issue --email E --private-key-file PATH")
    }
    guard let privateKeyFile = flagValue("--private-key-file", in: rest) else {
        fail("Usage: qreata-license issue --email E --private-key-file PATH")
    }

    do {
        let privateKeyBase64 = try String(contentsOf: URL(fileURLWithPath: privateKeyFile), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = try LicenseCLICore.issue(email: email, privateKeyBase64: privateKeyBase64, now: Date())
        print(key)
    } catch {
        fail("Failed to issue license: \(error)")
    }

case "verify":
    guard let key = flagValue("--key", in: rest) else {
        fail("Usage: qreata-license verify --key K --public-key-file PATH")
    }
    guard let publicKeyFile = flagValue("--public-key-file", in: rest) else {
        fail("Usage: qreata-license verify --key K --public-key-file PATH")
    }

    do {
        let publicKeyBase64 = try String(contentsOf: URL(fileURLWithPath: publicKeyFile), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = try LicenseCLICore.verify(key: key, publicKeyBase64: publicKeyBase64)
        print("v: \(payload.v)")
        print("product: \(payload.product)")
        print("email: \(payload.email)")
        print("issuedAt: \(payload.issuedAt)")
    } catch {
        fail("License verification failed: \(error)")
    }

default:
    fail("Unknown command: \(command). Usage: qreata-license <generate-keypair|issue|verify> [options]")
}
