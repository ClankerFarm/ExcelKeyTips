import CryptoKit
import Foundation
import Testing
@testable import ExcelKeyTips

// Signature cases S2–S8 from the plan. Every key pair is made here and thrown away.

private struct Fixture {
    let key = Curve25519.Signing.PrivateKey()
    let zip = Data("made-up zip bytes for a test release".utf8)
    var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }
    /// The .sig file as release-sign.swift writes it: base64 and a newline.
    func sig(for data: Data, by signer: Curve25519.Signing.PrivateKey? = nil) throws -> Data {
        Data(((try (signer ?? key).signature(for: data)).base64EncodedString() + "\n").utf8)
    }
}

@Test func s2ValidSignatureIsAccepted() throws {
    let f = Fixture()
    #expect(Updater.signatureProblem(zip: f.zip, signature: try f.sig(for: f.zip), publicKeys: [f.publicKey]) == nil)
}

@Test func s3MissingSignatureIsRefused() {
    let f = Fixture()
    let problem = Updater.signatureProblem(zip: f.zip, signature: nil, publicKeys: [f.publicKey])
    #expect(problem?.contains("the release is not signed") == true)
}

@Test func s4SignatureByAnotherKeyIsRefused() throws {
    let f = Fixture()
    let other = Curve25519.Signing.PrivateKey()
    let problem = Updater.signatureProblem(zip: f.zip, signature: try f.sig(for: f.zip, by: other), publicKeys: [f.publicKey])
    #expect(problem?.contains("signature is not valid") == true)
}

@Test func s5ZipChangedAfterSigningIsRefused() throws {
    let f = Fixture()
    let sig = try f.sig(for: f.zip)
    var changed = f.zip
    changed.append(0x00)   // a new .sha256 would match this zip; the signature does not
    #expect(Updater.signatureProblem(zip: changed, signature: sig, publicKeys: [f.publicKey])?.contains("signature is not valid") == true)
}

@Test(arguments: [
    "not base64 at all!!",
    Data(repeating: 7, count: 63).base64EncodedString(),   // one byte short
    Data(repeating: 7, count: 65).base64EncodedString(),   // one byte long
    "\u{FF}\u{FE}",
])
func s6MalformedSignatureIsRefusedWithoutCrash(text: String) {
    let f = Fixture()
    #expect(Updater.signatureProblem(zip: f.zip, signature: Data(text.utf8), publicKeys: [f.publicKey]) != nil)
}

@Test func s6NonUTF8SignatureIsRefusedWithoutCrash() {
    let f = Fixture()
    #expect(Updater.signatureProblem(zip: f.zip, signature: Data([0xC3, 0x28, 0xFF]), publicKeys: [f.publicKey]) != nil)
}

@Test func s7EmptySignatureIsRefusedWithoutCrash() {
    let f = Fixture()
    #expect(Updater.signatureProblem(zip: f.zip, signature: Data(), publicKeys: [f.publicKey]) != nil)
    #expect(Updater.signatureProblem(zip: f.zip, signature: Data("\n".utf8), publicKeys: [f.publicKey]) != nil)
}

@Test func rotationAcceptsEitherKeyInTheList() throws {
    let f = Fixture()
    let newKey = Curve25519.Signing.PrivateKey()
    let keys = [f.publicKey, newKey.publicKey.rawRepresentation.base64EncodedString()]
    #expect(Updater.signatureProblem(zip: f.zip, signature: try f.sig(for: f.zip), publicKeys: keys) == nil)
    #expect(Updater.signatureProblem(zip: f.zip, signature: try f.sig(for: f.zip, by: newKey), publicKeys: keys) == nil)
    #expect(Updater.signatureProblem(zip: f.zip, signature: try f.sig(for: f.zip, by: .init()), publicKeys: keys) != nil)
}

@Test func noKeysMeansNothingIsAccepted() throws {
    let f = Fixture()
    #expect(Updater.signatureProblem(zip: f.zip, signature: try f.sig(for: f.zip), publicKeys: []) != nil)
}

@Test func builtInPublicKeysAreValidEd25519Keys() throws {
    #expect(!Updater.publicKeys.isEmpty)
    for key in Updater.publicKeys {
        let raw = try #require(Data(base64Encoded: key))
        #expect((try? Curve25519.Signing.PublicKey(rawRepresentation: raw)) != nil)
    }
}

@Test func updatesComeFromTheOrganisationRepo() {
    #expect(Updater.repo == "ClankerFarm/ExcelKeyTips")
}

// S8: the version picker lists only signed releases.

private func releaseJSON(_ tag: String, prerelease: Bool = false, signed: Bool) -> [String: Any] {
    var names = ["ExcelKeyTips.dmg", "ExcelKeyTips.zip", "ExcelKeyTips.zip.sha256"]
    if signed { names.append("ExcelKeyTips.zip.sig") }
    return ["tag_name": tag, "prerelease": prerelease, "draft": false,
            "assets": names.map { ["name": $0, "url": "https://api.github.com/assets/\(tag)/\($0)"] }]
}

@Test func s8PickerShowsOnlySignedReleases() {
    let list = [
        releaseJSON("v1.0.14-beta.1", prerelease: true, signed: true),
        releaseJSON("v1.0.13", signed: true),
        releaseJSON("v1.0.12", signed: false),
        releaseJSON("v1.0.11-beta.1", prerelease: true, signed: false),
    ]
    let tags = Updater.installableReleases(from: list).map(\.tag)
    #expect(tags == ["v1.0.14-beta.1", "v1.0.13"])
}

@Test func s8BetaChannelSkipsANewerUnsignedRelease() {
    let list = [
        releaseJSON("v1.0.14-beta.2", prerelease: true, signed: false),
        releaseJSON("v1.0.14-beta.1", prerelease: true, signed: true),
    ]
    let picked = Updater.pickRelease(from: list, beta: true)
    #expect(picked?["tag_name"] as? String == "v1.0.14-beta.1")
}

@Test func signedReleaseCarriesItsSignatureURL() throws {
    let release = try #require(Updater.installableReleases(from: [releaseJSON("v1.0.13", signed: true)]).first)
    #expect(release.sigURL.lastPathComponent == "ExcelKeyTips.zip.sig")
}

@Test func semverVersionKeyOrderingAcrossMinorVersions() throws {
    let ordered = ["v1.0.14", "v1.1.0-beta.1", "v1.1.0-beta.2", "v1.1.0", "v1.1.1-beta.1", "v1.1.1"]
        .compactMap(Updater.VersionKey.init(tag:))
    #expect(ordered.count == 6)
    for i in 0..<(ordered.count - 1) {
        #expect(ordered[i] < ordered[i + 1])
    }
}

@Test func betaChannelPicks110BetaOver1014() {
    let list = [
        releaseJSON("v1.0.14", prerelease: false, signed: true),
        releaseJSON("v1.1.0-beta.1", prerelease: true, signed: true),
    ]
    let picked = Updater.pickRelease(from: list, beta: true)
    #expect(picked?["tag_name"] as? String == "v1.1.0-beta.1")
    #expect(Updater.installableReleases(from: list).map(\.tag) == ["v1.1.0-beta.1", "v1.0.14"])
}
