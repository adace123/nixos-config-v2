#!/usr/bin/env bash
# Bluetooth accessory battery for the OmniShell battery widget.
#
# Pushes `bluetooth.batteries`, one "category<TAB>percent<TAB>charging<TAB>name"
# line per connected Bluetooth accessory. The helper reads IOKit's accessory power
# sources — the records behind `pmset -g accps` and Control Center's accessory
# battery — because nothing else in the shell can: widgets cannot launch processes,
# and OmniWM's own `ctx.data.bluetooth` is gated on a Bluetooth TCC grant that this
# machine has not given.
#
# Re-pushing an unchanged value so a relaunched bar redraws it, and retrying a
# failed push on the next tick, both live in publish.sh — watchers.nix sources it
# into this script and owns the shell options (`nounset`, `pipefail`, no `errexit`).

tick=30

while :; do
	if rows=$(bluetooth-battery 2>/dev/null); then
		publish bluetooth.batteries "$rows"
	fi
	sleep "$tick"
done
