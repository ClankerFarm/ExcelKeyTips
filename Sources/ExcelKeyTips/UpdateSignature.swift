import CryptoKit
import Foundation

/// Ed25519 signatures on update zips.
/// Format: the public key is the raw 32-byte key in base64; ExcelKeyTips.zip.sig holds the raw
/// 64-byte signature over the zip's bytes, in base64 (whitespace around it is ignored).
/// tools/release-sign.swift writes both.
enum UpdateSignature {
    /// True only when `signature` (the .sig file's contents) is a valid signature of `data`
    /// by `publicKey` (base64). Any malformed input is false, never a crash.
    static func verify(data: Data, signature: Data, publicKey: String) -> Bool {
        guard
            let sigText = String(data: signature, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            let sig = Data(base64Encoded: sigText), sig.count == 64,
            let keyData = Data(base64Encoded: publicKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else { return false }
        return key.isValidSignature(sig, for: data)
    }
}
