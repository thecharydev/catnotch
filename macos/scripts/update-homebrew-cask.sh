#!/bin/bash
# Updates Casks/catnotch.rb in a local checkout of thecharydev/homebrew-tap.
# Enforces semver format, prevents accidental downgrades, supports idempotent retries,
# and validates Ruby syntax.
set -euo pipefail

VERSION="${1:?usage: update-homebrew-cask.sh VERSION SHA256 TAP_DIR [ALLOW_DOWNGRADE]}"
SHA256="${2:?usage: update-homebrew-cask.sh VERSION SHA256 TAP_DIR [ALLOW_DOWNGRADE]}"
TAP_DIR="${3:?usage: update-homebrew-cask.sh VERSION SHA256 TAP_DIR [ALLOW_DOWNGRADE]}"
ALLOW_DOWNGRADE="${4:-false}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$SCRIPT_DIR/../packaging/homebrew/catnotch.rb"
CASK_FILE="$TAP_DIR/Casks/catnotch.rb"

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid stable version '$VERSION' (expected X.Y.Z)" >&2
  exit 1
fi

if ! [[ "$SHA256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "Invalid SHA256 '$SHA256'" >&2
  exit 1
fi

mkdir -p "$TAP_DIR/Casks"

if [ -f "$CASK_FILE" ]; then
  CURRENT_VERSION=$(python3 -c '
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r"^\s*version\s+\"([^\"]+)\"", text, re.M)
print(m.group(1) if m else "")
' "$CASK_FILE")
  CURRENT_SHA=$(python3 -c '
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r"^\s*sha256\s+\"([^\"]+)\"", text, re.M)
print(m.group(1) if m else "")
' "$CASK_FILE")

  if [ -n "$CURRENT_VERSION" ]; then
    CMP=$(python3 -c '
import sys
cur = tuple(int(x) for x in sys.argv[1].split("."))
nxt = tuple(int(x) for x in sys.argv[2].split("."))
print("same" if cur == nxt else ("downgrade" if nxt < cur else "upgrade"))
' "$CURRENT_VERSION" "$VERSION")

    if [ "$CMP" = "downgrade" ] && [ "$ALLOW_DOWNGRADE" != "true" ]; then
      echo "Refusing to downgrade cask from $CURRENT_VERSION to $VERSION (pass ALLOW_DOWNGRADE=true to override)" >&2
      exit 1
    fi

    if [ "$CMP" = "same" ] && [ "$CURRENT_SHA" = "$SHA256" ]; then
      echo "Cask is already at $VERSION ($SHA256); nothing to update."
      ruby -c "$CASK_FILE"
      exit 0
    fi
  fi

  python3 -c '
import re, sys
path, ver, sha = sys.argv[1:4]
text = open(path).read()
text, n_ver = re.subn(r"^(\s*version\s+)\"[^\"]+\"", r"\g<1>" + "\"" + ver + "\"", text, count=1, flags=re.M)
text, n_sha = re.subn(r"^(\s*sha256\s+)\"[^\"]+\"", r"\g<1>" + "\"" + sha + "\"", text, count=1, flags=re.M)
if n_ver != 1 or n_sha != 1:
    raise SystemExit(f"Expected 1 version and 1 sha256 line, replaced {n_ver} and {n_sha}")
open(path, "w").write(text)
' "$CASK_FILE" "$VERSION" "$SHA256"
else
  python3 -c '
import sys
tmpl, out, ver, sha = sys.argv[1:5]
lines = [l for l in open(tmpl).read().splitlines() if not l.startswith("#")]
text = "\n".join(lines).replace("VERSION", ver).replace("SHA256", sha) + "\n"
open(out, "w").write(text)
' "$TEMPLATE" "$CASK_FILE" "$VERSION" "$SHA256"
fi

ruby -c "$CASK_FILE"
echo "Updated $CASK_FILE to $VERSION ($SHA256)"
