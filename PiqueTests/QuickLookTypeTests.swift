import XCTest
import UniformTypeIdentifiers
@testable import Pique

/// Quick Look offers a file to the extension only when the file's content type is in
/// `QLSupportedContentTypes`; it doesn't go by file extension. An extension that macOS
/// resolves to some other type, or to a dynamic `dyn.…` type when no installed app
/// declares one, never reaches Pique (issue #40: `.toml` on Macs without Xcode).
///
/// Running the tests launches the host app, which registers it and its embedded extension
/// with Launch Services, so these checks see Pique's own type declarations as macOS does.
final class QuickLookTypeTests: XCTestCase {

    /// `.ts` is an MPEG-2 transport stream to macOS itself; claiming that type would take
    /// over video previews, so TypeScript files with that extension can't be previewed.
    /// `d.ts` is not a path extension of its own: `index.d.ts` has the extension `ts`.
    private let knownUnreachable: Set<String> = ["ts", "d.ts"]

    private func extensionAttributes() throws -> [String: Any] {
        let appex = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appendingPathComponent("PiquePreview.appex"))
        let info = try XCTUnwrap(Bundle(url: appex)?.infoDictionary, "PiquePreview.appex not embedded")
        let ext = try XCTUnwrap(info["NSExtension"] as? [String: Any])
        return try XCTUnwrap(ext["NSExtensionAttributes"] as? [String: Any])
    }

    private func importedDeclarations() throws -> [[String: Any]] {
        let appex = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appendingPathComponent("PiquePreview.appex"))
        let info = try XCTUnwrap(Bundle(url: appex)?.infoDictionary)
        return try XCTUnwrap(info["UTImportedTypeDeclarations"] as? [[String: Any]])
    }

    func testEveryListedExtensionResolvesToASupportedType() throws {
        let attributes = try extensionAttributes()
        let supported = Set(try XCTUnwrap(attributes["QLSupportedContentTypes"] as? [String]))
        let extensions = try XCTUnwrap(attributes["QLFileExtensions"] as? [String])
        for ext in extensions where !knownUnreachable.contains(ext) {
            let type = UTType(filenameExtension: ext)
            XCTAssertNotEqual(type?.isDynamic, true, ".\(ext) has no declared type: \(type?.identifier ?? "nil")")
            XCTAssertTrue(
                supported.contains(type?.identifier ?? ""),
                ".\(ext) resolves to \(type?.identifier ?? "nil"), which QLSupportedContentTypes doesn't list")
        }
    }

    func testEveryImportedTypeIsSupported() throws {
        let supported = Set(try XCTUnwrap(extensionAttributes()["QLSupportedContentTypes"] as? [String]))
        for declaration in try importedDeclarations() {
            let identifier = try XCTUnwrap(declaration["UTTypeIdentifier"] as? String)
            XCTAssertTrue(supported.contains(identifier), "\(identifier) is declared but not previewed")
        }
    }

    func testTOMLIsDeclaredByPique() throws {
        let identifiers = try importedDeclarations().compactMap { $0["UTTypeIdentifier"] as? String }
        XCTAssertTrue(identifiers.contains("public.toml"), "issue #40: don't rely on Xcode declaring it")
    }
}
