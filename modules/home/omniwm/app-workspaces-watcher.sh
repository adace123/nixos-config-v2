#!/usr/bin/env bash
# OmniWM window and display events, one run per event.
#
# Runs from the launchd agent in agents.nix (`omniwmctl watch` with `--exec`), so
# `omniwmctl` and `jq` come from the derivation's `runtimeInputs` and this needs
# nothing from the caller's PATH. It also runs with `nounset` and `pipefail` but
# deliberately *without* `errexit` (see `mkWatcher`): a display change is exactly
# when OmniWM is busy, and one failed IPC call must not end the agent.
#
# Everything it decides is read live over IPC rather than out of the event
# payload, so it finds the state it is looking for and does nothing when the event
# was about a window or a display it has no opinion on.
#
# The bundle ids and workspace names arrive as shell variables, sourced from a
# file generated out of apps.nix, so what this reconciles stays tied to the rules
# that assign them.
#
# `omniwmctl` needs `general.ipcEnabled` (set in settings.nix). OmniWM's IPC socket
# is same-user only — 0600 in ~/Library/Application Support, plus a token file —
# which is the trust boundary its documentation states.

# `omniwmctl watch` writes one event envelope to this process's stdin and waits
# for it to exit. Drain it: the reconcile below wants live state, and a child that
# leaves the pipe unread upsets the writer. Keep the envelope rather than
# discarding it, because its `channel` is what tells the lid handler at the bottom
# that a display actually came or went, rather than a window merely moving.
event=$(cat) || event=""

# A display that goes away — lid closed, monitor unplugged — takes its workspaces
# with it. The windows survive, but they have no display left to be drawn on,
# which reads as "the app is running and clicking its Dock icon does nothing".
# This pulls back the ones whose frames ended up off every remaining display.
# OmniWM answers `no_change` when there are none, so running it on every event
# costs one no-op IPC call and never moves a window the user parked somewhere on
# purpose.
omniwmctl command rescue-offscreen-windows >/dev/null 2>&1 || true

displays=$(omniwmctl query displays --fields id,name,active-workspace --format json) || exit 0

dia_bundle=$OMNIWM_DIA_BUNDLE_ID
dia_home=$OMNIWM_DIA_WORKSPACE
ghostty_bundle=$OMNIWM_GHOSTTY_BUNDLE_ID
ghostty_home=$OMNIWM_GHOSTTY_WORKSPACE
tv_home=$OMNIWM_TV_WORKSPACE

# Name of the workspace a displays payload says the TV is showing — empty when no
# display is named like a TV, and empty when the TV is showing nothing at all.
tv_showing() {
	printf '%s' "$1" | jq -r '
		[.result.payload.displays[]? | select((.name // "") | test("tv"; "i"))]
		| first // {}
		| .activeWorkspace.rawName // ""'
}

# The TV is whichever connected display's name mentions it. Dia belongs on the
# workspace that display is showing — a workspace belongs to one display at a
# time, so naming that workspace is the same as naming the TV — and on the
# browsers' workspace when there is no such display.
tv_connected=$(printf '%s' "$displays" | jq -r '
	[.result.payload.displays[]? | select((.name // "") | test("tv"; "i"))]
	| length > 0')
tv_workspace=$(tv_showing "$displays")

# A TV that is connected and showing nothing gets the TV workspace put on it.
# Roles are positional, so the `tertiary` assignment the specs give that workspace
# only reaches the TV when three displays are up — the built-in, the monitor and
# the TV. With the monitor away or the lid closed the TV sorts second and takes
# `secondary`, `tertiary` has no display at all, and the TV workspace falls back
# to the built-in: the TV is left blank, `tv_workspace` below comes back empty,
# and the reconcile has nothing to aim Dia at, so it parks the browser on the
# browsers' workspace instead. Naming the workspace outright is the only placement
# that does not depend on how many displays happen to be connected.
#
# `move-to-monitor` walks the routing grid rather than the display frames, so
# which direction reaches the TV depends on how the desk is arranged in OmniWM's
# own Monitors settings — a grid preserved from the live file rather than
# committed here. Try each until one lands: a direction with no display behind it
# answers `not_found` and moves nothing, and the loop stops as soon as the TV
# reports a workspace, so this costs one IPC call in the common case and nothing
# at all once the TV has its workspace. `--force` overrides the configured
# assignment for this placement only; the settings file keeps `tertiary`, so the
# next display change starts the loop over rather than leaving a stale override
# behind.
if [ "$tv_connected" = true ] && [ -z "$tv_workspace" ]; then
	for direction in up right down left; do
		omniwmctl workspace move-to-monitor "$tv_home" "$direction" --force >/dev/null 2>&1 || true
		tv_workspace=$(tv_showing "$(omniwmctl query displays --fields id,name,active-workspace --format json)")
		if [ -n "$tv_workspace" ]; then
			break
		fi
	done
fi

windows=$(omniwmctl query windows --fields id,app,workspace --format json) || exit 0

# One line per window that is in the wrong place: its id, and the workspace it
# belongs on. A window that is already home costs nothing but the query, and a
# move that changes nothing reports `no_change`.
while IFS=$'\t' read -r window target; do
	if [ -z "$window" ]; then continue; fi
	omniwmctl window move-to-workspace "$window" "$target" >/dev/null 2>&1 || true
done < <(printf '%s' "$windows" | jq -r \
	--arg dia "$dia_bundle" --arg dia_home "$dia_home" \
	--arg tv_workspace "$tv_workspace" \
	--arg ghostty "$ghostty_bundle" --arg ghostty_home "$ghostty_home" '
	.result.payload.windows[]?
	| select(.app.bundleId? == $dia or .app.bundleId? == $ghostty)
	| (if .app.bundleId == $dia and $tv_workspace != ""
	   then $tv_workspace
	   elif .app.bundleId == $dia
	   then $dia_home
	   else $ghostty_home
	   end) as $target
	| select((.workspace.rawName // "") != $target)
	| [.id, $target] | @tsv')

# Closing the lid gets the browser onto the monitor, but the monitor comes back up
# on whichever workspace it was last showing — usually the terminals — so the
# browser that just migrated is on a workspace nobody is looking at. Put it on the
# browsers' workspace, once per display change and only in clamshell: keying on
# the event channel rather than the lid alone is what keeps this out of the way,
# because a window event cannot re-trigger it and switching workspace afterwards
# stays put.
#
# The `ioreg` output is captured rather than piped into `grep -q`: under
# `pipefail`, a `grep` that exits before `ioreg` has finished writing makes the
# pipeline fail on SIGPIPE, which would read as "not in clamshell".
#
# `/usr/sbin/ioreg` is written out in full: only `runtimeInputs` is on PATH, and
# ioreg is an Apple binary, not a package.
case "$event" in
*display-changed*)
	clamshell=$(/usr/sbin/ioreg -r -k AppleClamshellState -d 4 2>/dev/null) || clamshell=""
	case "$clamshell" in
	*'"AppleClamshellState" = Yes'*)
		omniwmctl workspace focus-name "$dia_home" >/dev/null 2>&1 || true
		;;
	esac
	;;
esac
