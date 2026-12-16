# shellcheck shell=bash
# Re-pushing a widget's runtime values, shared by every watcher that has some
# (watchers.nix sources this into each of them).
#
# A `shell set` value lives only as long as OmniWM does, so a relaunched bar would
# draw nothing until a value changed. An unchanged payload is therefore re-pushed
# every OMNIWM_REFRESH seconds; a changed one goes out on the next tick.
#
# A failed push leaves the last-pushed payload alone on purpose, so the next tick
# retries it instead of waiting out the refresh.

OMNIWM_REFRESH=${OMNIWM_REFRESH:-30}

_omniwm_payload=""
_omniwm_pushed_at=0

# publish <key> <value> [<key> <value> ...]
#
# An empty value unsets that key. Returns non-zero when any push failed.
publish() {
	local payload="" rc=0
	for value in "$@"; do
		payload+="$value"$'\x1e'
	done

	if [ "$payload" = "$_omniwm_payload" ] &&
		[ $((SECONDS - _omniwm_pushed_at)) -lt "$OMNIWM_REFRESH" ]; then
		return 0
	fi

	while [ "$#" -gt 1 ]; do
		if [ -z "$2" ]; then
			omniwmctl shell unset "$1" >/dev/null 2>&1 || rc=1
		else
			omniwmctl shell set "$1" "$2" >/dev/null 2>&1 || rc=1
		fi
		shift 2
	done

	if [ "$rc" -eq 0 ]; then
		_omniwm_payload=$payload
		_omniwm_pushed_at=$SECONDS
	fi

	return "$rc"
}
