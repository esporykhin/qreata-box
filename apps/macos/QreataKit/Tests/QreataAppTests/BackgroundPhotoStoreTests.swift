import AppKit
import XCTest
@testable import QreataApp

final class BackgroundPhotoStoreTests: XCTestCase {
    func testImportCopiesImageIntoProjectAndReturnsRelativeReference() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("test.qreataproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("My photo.png")
        try pngData().write(to: source)

        let reference = try BackgroundPhotoStore.importPhoto(from: source, into: project)

        XCTAssertTrue(reference.hasPrefix("assets/backgrounds/My-photo-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.appendingPathComponent(reference).path))
    }

    func testRemoveDeletesManagedPhotoOnly() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("test.qreataproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("photo.png")
        try pngData().write(to: source)
        let reference = try BackgroundPhotoStore.importPhoto(from: source, into: project)

        try BackgroundPhotoStore.removeManagedPhoto(reference, from: project)
        try BackgroundPhotoStore.removeManagedPhoto(source.path, from: project)

        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent(reference).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testImportRejectsNonImage() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("test.qreataproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("notes.txt")
        try Data("not an image".utf8).write(to: source)

        XCTAssertThrowsError(try BackgroundPhotoStore.importPhoto(from: source, into: project))
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-background-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func pngData() -> Data {
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.systemPink.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()
        let representation = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return representation.representation(using: .png, properties: [:])!
    }
}
