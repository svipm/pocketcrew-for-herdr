# Herdr Core integration plan

This document tracks the Herdr Core integration. The app currently remains in local preview mode. The setup screen saves host profiles and SSH credentials through local profile and Keychain stores. Host-key trust evaluation exists in the profile store, but SSH has not been added, so no presented key can yet be checked or approved in the UI.

Herdr Core documents hc connect as a JSON-RPC 2.0 stream over stdin/stdout. An SSH client can run it remotely, sending one JSON-RPC message per line. hello reports the protocol generation and supported methods. The project has bounded line framing, JSON value types, typed terminal/status/send models, and a request/response client with response matching, timeouts, cancellation, and notification delivery. These pieces are not yet connected to SSH or the UI.

events.subscribe turns its plain connection into a notification stream. The client must therefore reserve a separate SSH exec channel for event updates while it keeps a request/response channel available for terminal.list, terminal.read, and terminal.send. The initial live inbox can instead poll terminal.list when it is foregrounded. A terminal's live output uses terminal.attach in the separate framed protocol, so that work should follow the initial inbox flow rather than being simulated as chat text.

## Milestone order

1. Select an iOS SSH implementation and verify its authentication and host-key validation interfaces.
2. Integrate SSH host-key verification: display the first fingerprint for explicit approval and stop if a previously trusted key changes.
3. Add SSH exec transport for hc connect. Connect the transport to the existing bounded JSON-line framing and JSON-RPC client.
4. Negotiate the core version with hello, fetch sessions with terminal.list, and update the foreground inbox from refreshes. If using events.subscribe, dedicate a second hc connect SSH channel to notifications.
5. Connect terminal.read and terminal.send to the session view. Show the Core's send result separately from the Agent's later response. A blocked session must require a deliberate user action before setting force; never force-send automatically. The Core reports a program's own status word; map known states while preserving the original value.
6. Implement the framed terminal.attach stream for a real terminal view, including terminal resize, focus, detach, and reconnect behavior. Its first paint plus live raw output feed a terminal renderer; keys go back as stream data.

## Connection and privacy constraints

- Connect directly over SSH. The phone must be able to reach the computer, for example over a private Tailscale network; public SSH exposure is not a requirement.
- Never accept an SSH host key silently or use an accept-anything validator.
- Keep SSH credentials and private key material in Keychain. Do not log prompts, terminal data, or credentials.
- Keep network transport, JSON-RPC, Herdr data models, and SwiftUI presentation in separate modules.
- Treat Agent status as reported data. Herdr Core stores status reported by the running program; do not invent status by interpreting terminal text.
- Do not promise reliable background alerts until an explicit host-side notification design exists. iOS cannot be treated like a permanently running SSH client.

## Public protocol references

- [herdr-core API and connection modes](https://github.com/herdrdev/herdr-core/blob/master/schema/README.md)
- [Herdr Core OpenRPC schema](https://github.com/herdrdev/herdr-core/tree/master/schema)
- [Community Herdr Mobile, feature and setup reference](https://github.com/XicuM/herdr-mobile)
- [Heeler, native iOS agent console and integration reference](https://github.com/ZingerLittleBee/Heeler)
- [Moshpit, iPhone terminal with Herdr support](https://github.com/Cluas/moshpit)

This project uses those public interfaces as compatibility references. It does not include source code from the Flutter client.
