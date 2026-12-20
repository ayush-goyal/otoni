# C3 Phone · experimental

Standalone iPhone voice control based on [anandx/skydive-ios](https://github.com/anandx/skydive-ios/tree/7203969d2e96a66694d8baa9103a905881eb4089). This directory uses [Apache 2.0](LICENSE). See [NOTICE](NOTICE) and [third-party notices](THIRD_PARTY_NOTICES.md). The Mac remote stays in the existing C3 project and has separate signing, pairing and storage.

## Build on macOS

Use Xcode 27, XcodeGen, Python 3, Git, ripgrep, Cargo and rustup. The upstream build fetches pinned dependencies and installs Rust 1.95.0 with iOS targets. For device signing, create an ignored local file named `Apps/Phone/Local.xcconfig` with `PROBE_TEAM = YOUR_TEAM_ID`. The default app identifier is `com.creedants.c3.phone`. Both app and tunnel require Network Extensions with Packet Tunnel support.

From the C3 repository root run

```sh
phone=$(bash Apps/Phone/prepare.sh) && cd "$phone" &&
  bash Scripts/build-macos.sh &&
  open C3Phone.xcodeproj
```

Each preparation makes a fresh generated directory under `.build`. Reuse it for subsequent builds. The XcodeGen spec is maintained here, and `phone.patch` adapts the pinned source. Make changes here, outside the generated directory. The build creates an unsigned app. Select C3Phone and a physical iPhone with Developer Mode in Xcode to sign and run.

## First device test

1. Test locally with a way back to the Mac independent of Tailscale. Sign in using an account with Skydive access. This unofficial integration may stop working if the service changes.
2. Cancel the VPN prompt and confirm Tailscale stays connected. Proceed with pairing only when ready to interrupt the VPN. Use the on-device instructions.
3. Use Settings → Test phone control to check local screen capture. Confirm that Cancel starts no check. Starting a voice session sends screen contents, including notifications, and microphone audio to OpenAI and allows actions in other apps. The shortcut also requires confirmation.
4. On a nonsensitive screen, try “Open Calculator and tap seven.” Stop the session. In Settings → Phone control → … → Disconnect, turn off the local tunnel and reconnect Tailscale. Confirm C3 can still reach the Mac.

Mac and phone actions are separate. Simultaneous Tailscale operation and cross-device orchestration are unverified.
