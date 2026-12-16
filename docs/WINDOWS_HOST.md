# Windows host setup

PocketCrew is currently a UI preview. Preparing the Windows host does not enable a live connection in the app: the iOS SSH transport and live inbox are still pending. Herdr Core is the host component; there is no separate PocketCrew desktop app to install.

## Required host components

- Herdr Core (`hc.exe`), running in the Windows account that owns the terminals.
- Windows OpenSSH Server, accepting connections from the phone's network.
- Tailscale on the PC and iPhone, signed into the same tailnet or otherwise allowed to communicate.

Check the Core independently of SSH:

```powershell
hc server status
hc ls
'{"jsonrpc":"2.0","id":1,"method":"hello","params":{"framed":false,"generation":null}}' | hc connect
```

Use the Microsoft OpenSSH Server Windows capability when possible. If Windows servicing cannot install it, the Microsoft-signed binaries from the official [Win32-OpenSSH releases](https://github.com/PowerShell/Win32-OpenSSH/releases) can be installed following that project's instructions.

## SSH access

Use the PC's Tailscale address, SSH port, and Windows user name. Authenticate using a configured SSH public key or that Windows account's password. A Windows Hello PIN is not an SSH password. Do not copy host private keys to the phone.

Before trusting the host on the phone, compare its fingerprint with the one displayed locally:

```powershell
ssh-keygen -lf C:\ProgramData\ssh\ssh_host_ed25519_key.pub
```

For a Tailscale-only deployment, bind the SSH server to loopback and the PC's Tailscale address. Limit the Windows firewall rule to the Tailscale interface or address as well. Save a backup before editing `C:\ProgramData\ssh\sshd_config`, validate with `sshd -t`, and restart the service only if validation passes. Preserve any pre-existing authentication configuration.

Set `sshd` to start automatically. Herdr Core must start as the user who owns the sessions. A scheduled task at that user's logon can run `hc.exe server start`; this does not keep sessions alive after Windows logout or shutdown.

When testing SSH from another computer, first run `hc --version`, then `hc connect`. For a PowerShell SSH default shell, an executable path with spaces needs the call operator, for example `& "C:/path/to/hc.exe" connect`.

## Limits

The host can be checked locally and over SSH without sending a prompt to an agent. The public release currently uses sample sessions, so mobile-to-host authentication and messaging must be verified after the real iOS SSH implementation is added.
