#!/usr/bin/env bash
set -euo pipefail

# Pinned to a reviewed upstream commit and hash-verified before exec: the
# installer runs sudo steps, and `HEAD` is whatever upstream serves at fetch
# time. Bump both values together.
BREW_INSTALL_REV=7986efac25016e41eed7e471666140c06f9d97cf
BREW_INSTALL_SHA256=5f333bbe53bc490e51e7ccb1df8779b3dd6ee73a1a7379efda216edb08ccb148

BREW_TMP="$(mktemp -t brew-install.XXXXXX)"
trap 'rm -f "$BREW_TMP"' EXIT

curl -fsSL "https://raw.githubusercontent.com/Homebrew/install/${BREW_INSTALL_REV}/install.sh" -o "$BREW_TMP"
if [ "$(shasum -a 256 "$BREW_TMP" | awk '{print $1}')" != "$BREW_INSTALL_SHA256" ]; then
	echo "Homebrew installer checksum mismatch — refusing to run it" >&2
	exit 1
fi
/bin/bash "$BREW_TMP"

# Add Homebrew to PATH idempotently (don't append twice)
if [[ $(uname -m) == "arm64" ]]; then
	BREW_BIN=/opt/homebrew/bin/brew
else
	BREW_BIN=/usr/local/bin/brew
fi

if ! grep -q "brew shellenv" ~/.zprofile 2>/dev/null; then
	echo "eval \"\$($BREW_BIN shellenv)\"" >>~/.zprofile
fi
eval "$($BREW_BIN shellenv)"

echo "Homebrew installed successfully!"
