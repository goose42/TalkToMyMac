# Releasing

Releases are built on a Mac and hosted on GitHub Releases. There's no CI build and no Apple developer
account. People install with `scripts/install.sh`, and installed copies update themselves with
[Sparkle](https://sparkle-project.org).

## Making a release

From an up-to-date `main` with nothing uncommitted:

```sh
make release VERSION=1.2.3   # tests, builds and signs into build/release; uploads nothing
make publish VERSION=1.2.3   # asks first, then tags v1.2.3 and publishes it
```

macOS may ask for your login password so that `generate_appcast` can use the Sparkle key. The build waits
until you answer.

Try `build/release/TalkToMyMac.app` before publishing. Every installed copy checks once a day, so
publishing offers the update to everyone. There's no way to take an update back: release a higher version.

The version comes from `VERSION` alone; the one in `Info.plist` is only used by source builds.

| File | Used by |
|---|---|
| `TalkToMyMac.zip` | the installer and in-app updates |
| `appcast.xml` | the app, at `releases/latest/download/appcast.xml`, to find the newest version |
| `install.sh` | the `curl` command in the README |

`latest` skips drafts and prereleases, so neither reaches users.

## The two signing keys

Both exist only in the login keychain of the Mac that makes releases. **Back up both.**

| Key | If it's lost |
|---|---|
| "TalkToMyMac Dev" certificate | macOS ties Microphone and Accessibility access to it, so users would have to grant them again. `install.sh` must also be changed to accept the new one. |
| Sparkle key (keychain account `talktomymac`) | Updates still install while the certificate is the same. Put the new public key in `scripts/release-common.sh`. |
| Both | Installed copies refuse every update. Users have to run the `curl` command again. |

To back up, keeping the files in a password manager and deleting them afterwards:

- **Certificate:** in Keychain Access → login → My Certificates, right-click "TalkToMyMac Dev" and export it as a `.p12`.
- **Sparkle key:** `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account talktomymac -x sparkle.key`

To restore on another Mac, open the `.p12`, set the certificate to Always Trust for code signing in Keychain
Access, and run `generate_keys --account talktomymac -f sparkle.key`. Don't run `make setup-signing` there
first: it makes a different certificate with the same name.

## Why it's signed this way

- The certificate is self-signed, so macOS blocks the app if it's downloaded with a browser. `curl` doesn't
  mark downloads as quarantined, so the installer isn't affected, and neither are Sparkle's updates.
- Only `make release` adds the update settings to `Info.plist`. Copies built with `make install` may be signed
  with another certificate, so they never update themselves.
