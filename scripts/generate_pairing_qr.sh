#!/usr/bin/env bash
set -euo pipefail

# Generates a PocketCrew one-tap pairing deep link (and optional QR PNG on macOS) for this host.
HOST="${1:-$(ipconfig getifaddr en0 2>/dev/null || hostname)}"
USER_NAME="${2:-$(whoami)}"
KEY_PATH="${3:-$HOME/.ssh/pocketcrew_local_ed25519}"
VNC_PW="${4:-}"
OUT_QR="${5:-/tmp/pocketcrew-pair-qr.png}"
HOST_NAME="${HOST_NAME:-$(scutil --get ComputerName 2>/dev/null || hostname -s)}"

if [[ ! -f "$KEY_PATH" ]]; then
  echo "Private key not found at $KEY_PATH" >&2
  echo "Usage: $0 [host-ip] [ssh-user] [ed25519-private-key-path] [optional-vnc-password] [out-qr.png]" >&2
  exit 1
fi

FP=""
if [[ -f /etc/ssh/ssh_host_ed25519_key.pub ]]; then
  FP="$(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print $2}')"
fi

LINK="$(python3 - "$HOST_NAME" "$HOST" "$USER_NAME" "$KEY_PATH" "$FP" "$VNC_PW" <<'PY'
import sys, json, base64
from pathlib import Path

name, host, user, key_path, fp, vncpw = sys.argv[1:7]
payload = {
    "v": 1,
    "name": name,
    "host": host,
    "port": 22,
    "user": user,
    "key": Path(key_path).read_text().strip(),
    "mode": "cli",
    "shell": "posix",
    "cmd": "herdr",
    "screen": "tunnel",
    "shost": "127.0.0.1",
    "sport": 6080,
    "spath": "/vnc.html",
}
if fp:
    payload["fp"] = fp
if vncpw:
    payload["vncpw"] = vncpw
raw = json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
b64 = base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")
print("pocketcrew://pair?data=" + b64)
PY
)"

echo "$LINK"

if command -v swift >/dev/null 2>&1; then
  swift - "$LINK" "$OUT_QR" <<'SWIFT'
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

let link = CommandLine.arguments[1]
let outPath = CommandLine.arguments[2]
let filter = CIFilter(name: "CIQRCodeGenerator")!
filter.setValue(Data(link.utf8), forKey: "inputMessage")
filter.setValue("L", forKey: "inputCorrectionLevel")
let ciImage = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
let context = CIContext()
let cgImage = context.createCGImage(ciImage, from: ciImage.extent)!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, cgImage, nil)
CGImageDestinationFinalize(dest)
SWIFT
  echo "QR code saved to: $OUT_QR" >&2
fi
