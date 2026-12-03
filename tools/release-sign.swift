// Ed25519 signing for update zips (format: see Sources/ExcelKeyTips/UpdateSignature.swift).
//   swift tools/release-sign.swift keygen PRIVATE_OUT PUBLIC_OUT   new key pair, base64, files mode 600
//   swift tools/release-sign.swift sign PRIVATE_KEY FILE           prints the base64 signature
// Never prints the private key.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func write(_ text: String, to path: String) {
    let url = URL(fileURLWithPath: path)
    do {
        try Data((text + "\n").utf8).write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    } catch {
        fail("Kan ikke skrive \(path): \(error.localizedDescription)")
    }
}

let args = CommandLine.arguments
switch (args.count > 1 ? args[1] : "", args.count) {
case ("keygen", 4):
    let key = Curve25519.Signing.PrivateKey()
    write(key.rawRepresentation.base64EncodedString(), to: args[2])
    write(key.publicKey.rawRepresentation.base64EncodedString(), to: args[3])
case ("sign", 4):
    guard
        let text = try? String(contentsOfFile: args[2], encoding: .utf8),
        let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("Ugyldig privat nøkkel i \(args[2]).") }
    guard let data = FileManager.default.contents(atPath: args[3]) else { fail("Finner ikke \(args[3]).") }
    guard let sig = try? key.signature(for: data) else { fail("Signering feilet.") }
    print(sig.base64EncodedString())
default:
    fail("Bruk: release-sign.swift keygen PRIVAT_UT OFFENTLIG_UT | sign PRIVAT_NØKKEL FIL")
}
