// Spike: verifies a file with the app's own UpdateSignature code.
//   swiftc -o verify Sources/ExcelKeyTips/UpdateSignature.swift tools/spike-verify/main.swift
//   ./verify FILE SIG_FILE PUBLIC_KEY_FILE      prints "gyldig" (exit 0) or "ugyldig" (exit 1)
import Foundation

let a = CommandLine.arguments
guard a.count == 4,
      let data = FileManager.default.contents(atPath: a[1]),
      let sig = FileManager.default.contents(atPath: a[2]),
      let pub = try? String(contentsOfFile: a[3], encoding: .utf8)
else {
    FileHandle.standardError.write(Data("Bruk: verify FIL SIG_FIL OFFENTLIG_NØKKEL_FIL\n".utf8))
    exit(2)
}
if UpdateSignature.verify(data: data, signature: sig, publicKey: pub) {
    print("gyldig")
} else {
    print("ugyldig")
    exit(1)
}
