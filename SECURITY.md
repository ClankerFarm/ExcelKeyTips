# Security

Found a vulnerability? Please do not open a public issue. Use **Report a vulnerability** under the
*Security* tab of this repository (GitHub private vulnerability reporting).

## Signed updates

The app installs an update only if `ExcelKeyTips.zip.sig` is a valid Ed25519 signature of the zip
by one of the public keys built into the app (`Sources/ExcelKeyTips/UpdateKeys.swift`; normally
one). The release workflow signs the zip with the private key, which exists in two places only:
the `ED25519_KEY` secret of the `release` environment, and the shared password manager as a
backup. It is never committed, printed or sent anywhere else. Before publishing, the workflow
checks the signature against the keys in `UpdateKeys.swift`, so a wrong secret stops the release.

### Making the key (once, by a maintainer)

In your own terminal, not through Claude:

```bash
swift tools/release-sign.swift keygen ~/ekt-ed25519.key ~/ekt-ed25519.pub
gh secret set ED25519_KEY --env release -R ClankerFarm/ExcelKeyTips < ~/ekt-ed25519.key
```

Save the contents of `~/ekt-ed25519.key` in the shared password manager, then delete the file with
`rm ~/ekt-ed25519.key`. Put the contents of `~/ekt-ed25519.pub` (44 characters) into
`UpdateKeys.swift`.

### Rotating the key

If the private key may have leaked, or a maintainer with access leaves:

1. Make a new key pair as above, but do **not** set the secret yet.
2. Pull request 1: add the new public key to `UpdateKeys.swift` (keep the old one). Merge it; its
   release is signed with the old key, which the installed apps hold. Apps that install it now
   accept both keys.
3. Set the new private key as `ED25519_KEY` (this replaces the old secret). Replace the backup in
   the password manager.
4. Pull request 2: remove the old public key from `UpdateKeys.swift`. Its release is signed with
   the new key. From then on the old key is worthless to apps that update.

Limit: someone who has the old private key can sign a release just as well as you can, until users
have the version without the old key. At this scale that is accepted; it is why the key lives only
in the two places above. Do steps 2–4 the same day.
