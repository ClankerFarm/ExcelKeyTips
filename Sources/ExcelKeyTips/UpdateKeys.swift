// Public keys that update zips may be signed with (Ed25519, raw 32 bytes, base64). One per line.
// release.yml reads this file too: before publishing it checks the signature against these keys.
// Normally one key; two only while rotating (SECURITY.md). Never put a private key here.
let updatePublicKeys: [String] = [
    "tiD/PChF4eiXnhepD3AU97/aPwFpQUfL4SxH8F8R6Xs=",
]
