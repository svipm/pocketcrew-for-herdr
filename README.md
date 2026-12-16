# PocketCrew for Herdr

当前预览版本：**0.0.1**。iPhone 界面为简体中文，使用原生 SwiftUI 与 iOS 27 Liquid Glass 控件。

An iOS-native companion concept for triaging and replying to coding agents running on a user's own computer. The first milestone focuses on an inbox-first, chat-friendly interface with a terminal view always one tap away.

## Product choices

- Herdr: keep the agent inbox and direct-to-host model at the center.
- Alma: make the common path readable as a conversation instead of making the terminal the only view.
- Moshi: treat mobile as an active surface for short replies and attention, with a clear path back to terminal output.
- Paseo: keep sessions and workspaces organized so the app can grow beyond a single terminal.

The app uses SwiftUI and Apple's standard controls. Its working title is PocketCrew.

Comparable projects already cover this use case: [Herdr Mobile](https://github.com/XicuM/herdr-mobile) is a Flutter client, [Heeler](https://github.com/ZingerLittleBee/Heeler) is a native SwiftUI client, and [Moshpit](https://github.com/Cluas/moshpit) is an iPhone terminal with Herdr support. PocketCrew does not yet have a validated product differentiator. For now, treat it as a learning prototype for SwiftUI and the official Herdr Core interface, not as a feature-complete alternative. This repository is an independent implementation and does not copy their source code.

## Current state

This is a **local interactive UI prototype** (version 0.0.1). Its iPhone interface uses Simplified Chinese and native iOS 27 SwiftUI controls, including Liquid Glass for interactive controls. It includes sample sessions, inbox filters, session timelines, a message composer, a terminal snapshot, and a connection setup screen. Demo messages stay on the device; no SSH connection is attempted, and no message is sent to a computer yet. The Herdr Core layer now includes bounded newline framing, JSON value encoding, typed terminal and status models, and a request/response JSON-RPC client with response matching, timeouts, cancellation, and notification delivery.

The setup screen can save host profiles and SSH passwords or unencrypted OpenSSH private keys. Host details are stored locally and credentials are stored in Keychain. SSH host verification and the Herdr connection are not active yet, so saved profiles are not connected or tested. Live terminal data and message sending are not implemented. A macOS CI workflow is configured to run the iOS unit tests.

See [Windows host setup](docs/WINDOWS_HOST.md) for preparing a PC with Herdr Core, OpenSSH, and Tailscale. Host preparation is independent of the app's unfinished SSH transport.

## Open in Xcode

This project uses XcodeGen to keep the project definition readable. On a Mac with Xcode installed:

    brew install xcodegen
    xcodegen generate
    open PocketCrew.xcodeproj

The deployment target is iOS 27. The app uses native SwiftUI Liquid Glass controls and has no third-party dependencies. An XcodeGen-generated project is intentionally ignored; generate it locally or in CI.

GitHub Actions uses the `xcode-27` runner with Xcode 27.2 and the iOS 27.2 SDK. The workflow runs unit tests and archives the app for physical iOS devices. Its `PocketCrew-iOS27-unsigned-IPA` artifact contains an unsigned IPA, which must be signed with an Apple certificate and provisioning profile before installing it on an iPhone. This is still a preview app; packaging does not enable live Herdr connections.

## Privacy direction

The intended live product connects directly to the user's computer and does not require an account or hosted relay. SSH host keys must be verified, and any future private keys or passwords must be stored in the iOS Keychain. These protections are design requirements; they are not implemented by the UI prototype.

## License

MIT. See LICENSE.
