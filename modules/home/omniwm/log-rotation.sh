#!/usr/bin/env bash
# Bound the bar's watcher logs.
#
# launchd opens a job's StandardOutPath once and hands that file to the process, so
# the usual rename-and-recreate rotation — what newsyslog does — would leave the
# watcher writing into the rotated file, and truncating in place would leave its
# descriptor at the old offset, writing a sparse hole. Every watcher here is a
# stateless poller, so the honest fix is to truncate the log and let launchd start
# the watcher again: that is what `kickstart -k` does, and each watcher's KeepAlive
# is what makes the restart happen.
#
# The job list comes from agents.nix, so a watcher added there is covered without
# touching this file. Runs once a day, and restarts nothing while every log is
# under the cap.
#
# Runs with `nounset` and `pipefail` but without `errexit` (see `mkWatcher`): one
# log that cannot be measured must not stop the rest from being rotated.

cap_kib=512
log_dir="$HOME/Library/Logs"

read -r -a agents <<<"$OMNIWM_LOG_AGENTS"

for agent in "${agents[@]}"; do
	rotated=""

	for log in "$log_dir/$agent.log" "$log_dir/$agent.err.log"; do
		[ -e "$log" ] || continue

		size=$(wc -c <"$log" 2>/dev/null) || continue
		if [ "$size" -le $((cap_kib * 1024)) ]; then
			continue
		fi

		: >"$log"
		rotated=1
	done

	if [ -z "$rotated" ]; then
		continue
	fi

	# `/bin/launchctl` is written out in full: only this script's `runtimeInputs` is
	# on PATH, and launchctl is part of macOS rather than a package.
	/bin/launchctl kickstart -k "gui/$UID/$agent" 2>/dev/null || true
done
