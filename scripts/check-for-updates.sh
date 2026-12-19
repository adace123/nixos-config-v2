#!/usr/bin/env bash
set -euo pipefail

# Manual check: report whether `origin/main` carries a lockfile-only bump, pull
# it, and leave the activation to `just switch`.
#
# A push that touches anything besides `flake.lock` is reported and NOT pulled:
# modules, activation scripts, the justfile and CI all run code. Only a reviewed
# `git pull` / `just switch` may materialize those. The daily launchd agent in
# `modules/darwin/auto-update.nix` handles unattended lockfile bumps itself.

notify() {
	local title="$1" message="$2"
	if command -v terminal-notifier >/dev/null 2>&1; then
		terminal-notifier -title "$title" -message "$message" -timeout 0
	elif command -v osascript >/dev/null 2>&1; then
		osascript -e "display notification \"$message\" with title \"$title\""
	fi
}

echo "Checking for updates..."

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

if [ "$(git rev-parse --abbrev-ref HEAD)" != "main" ]; then
	echo "⚠️ Not on 'main' branch — skipping update check."
	exit 0
fi

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
	echo "⚠️ Uncommitted changes in $PROJECT_ROOT — skipping update check."
	notify "❄️ Nix Config Update Skipped" "Uncommitted changes in $PROJECT_ROOT"
	exit 0
fi

# Fetch latest from origin. Explicit refspec: `git fetch origin main` updates
# FETCH_HEAD, not necessarily refs/remotes/origin/main.
git fetch --quiet origin '+refs/heads/main:refs/remotes/origin/main'

LOCAL=$(git rev-parse HEAD)
REMOTE=$(git rev-parse refs/remotes/origin/main)

if [[ $LOCAL == "$REMOTE" ]]; then
	echo "✓ Already up to date"
	exit 0
fi

CHANGED=$(git diff --name-only "$LOCAL" "$REMOTE")
NON_LOCK=$(printf '%s\n' "$CHANGED" | grep -vx 'flake.lock' || true)
if [[ -n $NON_LOCK ]]; then
	COUNT=$(printf '%s\n' "$NON_LOCK" | wc -l | tr -d ' ')
	echo "⚠️ main moved with $COUNT non-lockfile change(s) — not pulling."
	printf '%s\n' "$NON_LOCK" | sed 's/^/    /'
	echo "Review it, then run 'git pull --ff-only' (or 'just switch') yourself."
	notify "❄️ Nix Config Update Needs Review" "main moved with $COUNT non-lockfile change(s). Review, then run 'just switch'."
	exit 0
fi

echo "❄️ Updates available to flake.lock!"
echo "  Local:  ${LOCAL:0:7}"
echo "  Remote: ${REMOTE:0:7}"
echo ""

echo "Pulling latest changes..."
if ! git merge --ff-only --quiet "$REMOTE"; then
	echo "⚠️ Merge conflict - manual intervention needed"
	notify "❄️ Nix Config Update Failed" "Merge conflict - manual intervention needed"
	exit 1
fi

notify "❄️ NixOS Update Available" "flake.lock updated. Run 'just switch' to apply."

echo ""
echo "✓ Updates pulled. Run 'just switch' to apply."
