#!/usr/bin/env bash
# T3 Code agent attention for the OmniShell bar.
#
# Reads T3 Code's own state database and pushes the threads that need a person as
# widget values, which the `t3-agents` widget draws like T3's sidebar. The database
# is used rather than the CLI because the CLI has no "list every thread" command:
# `t3 thread list` needs a `--project`, and `t3 project` only has
# add/remove/rename. Reading the projection tables is one cheap query per tick,
# where booting the app's bundled CLI would cost a Node start per project.
#
# Two values reach the widget:
#
#   t3.counts  one "state=N" pair per state present (needs, failed, working,
#              done), for the bar
#   t3.rows    one "state<TAB>provider<TAB>label<TAB>target" line per thread,
#              for the list. `target` is "<environment>/<thread>", the pair the
#              app's own thread links carry, so the widget can build a
#              `t3code://threads/<environment>/<thread>` deep link from it.
#
# A thread is "done" only when it settled after it was last visited, so the count
# means "finished while you were not looking" and shrinks as you read; a settled
# thread you have already seen is idle and is not pushed at all. Subagent threads
# are skipped (their parent already reports the work), and so are snoozed ones.
# Either value is unset when it would be empty.
#
# Re-pushing unchanged values so a relaunched bar redraws them, and retrying a
# failed push on the next tick, both live in publish.sh — watchers.nix sources it
# into this script and owns the shell options (`nounset`, `pipefail`, no `errexit`)
# plus the `PATH` launchd does not provide.
#
# The schema is treated as untrusted: if a T3 update renames a column the query
# fails, nothing is pushed, and the widget shows nothing rather than something
# wrong.

# The app may not have been started yet, and T3CODE_HOME moves this directory.
t3home="${T3CODE_HOME:-$HOME/.t3}"
db="$t3home/userdata/statev2.sqlite"

# The environment id, which a deep link needs as its first path segment: the
# desktop app's own thread links are https://app.t3.codes/threads/<env>/<thread>.
# A missing file is fine — the widget then just opens the app instead.
env_id=""
env_file="$t3home/userdata/environment-id"
[ -r "$env_file" ] && env_id=$(tr -d '[:space:]' <"$env_file")

# One row per live thread: its project, its latest run, and whether something is
# waiting on a person. `projection_projects` supplies the label the sidebar uses; a
# thread whose project is gone keeps its own title.
query=$(cat <<'SQL'
select
  t.thread_id as id,
  coalesce(t.provider_instance_id, t.default_provider) as provider,
  coalesce(p.title, '') as project,
  t.title as title,
  t.updated_at as updated,
  (select r.status from orchestration_v2_projection_runs r
     where r.thread_id = t.thread_id
     order by r.ordinal desc limit 1) as run,
  (select count(*) from orchestration_v2_projection_runtime_requests q
     where q.thread_id = t.thread_id and q.resolved_at is null) as pending,
  json_extract(t.payload_json, '$.settledAt') as settled,
  json_extract(t.payload_json, '$.lastVisitedAt') as visited,
  json_extract(t.payload_json, '$.snoozedUntil') as snoozed
from orchestration_v2_projection_threads t
left join projection_projects p
  on p.project_id = t.project_id and p.deleted_at is null
where t.deleted_at is null and t.archived_at is null
  -- Subagent threads are folded under their parent in T3's own sidebar; counting
  -- them here would report one agent bundle as three. Their id prefix is the only
  -- marker the projection keeps.
  and t.thread_id not like 'thread:subagent:%'
SQL
)

# Classification lives in one place; both values are derived from its output.
# `snoozed` and `settled`/`visited` are ISO-8601 UTC strings, so string order is
# time order.
classify=$(cat <<'JQ'
[ .[] | select(.snoozed == null or .snoozed < (now | todate)) ]
| map(. + {
    state: (if ((.pending // 0) > 0) then "needs"
            elif .run == "running" then "working"
            elif .run == "failed" then "failed"
            elif (.settled != null and (.visited == null or .settled > .visited)) then "done"
            else "idle" end)
  })
| map(select(.state != "idle"))
JQ
)

tick=5

while :; do
	if [ ! -r "$db" ]; then
		echo "t3-agents: no $db yet; retrying in 30s" >&2
		sleep 30
		continue
	fi

	# WAL readers do not block the app's writes; -readonly keeps us out of them.
	json=$(sqlite3 -readonly -json "$db" "$query" 2>/dev/null) || {
		sleep 10
		continue
	}

	rows_json=$(jq -c "$classify" <<<"$json" 2>/dev/null) || {
		sleep 10
		continue
	}

	counts=$(jq -r 'group_by(.state) | map("\(.[0].state)=\(length)") | join(" ")' <<<"$rows_json" 2>/dev/null || true)

	rows=""
	while IFS=$'\t' read -r state provider label target; do
		if [ -z "$state" ]; then continue; fi
		if [ ${#rows} -gt 3400 ]; then break; fi
		rows+="${state}"$'\t'"${provider:-agent}"$'\t'"$label"$'\t'"$target"$'\n'
	done < <(jq -r --arg env "$env_id" '
    map(. + { rank: ({ needs: 0, failed: 1, working: 2, done: 3 }[.state]) })
    | group_by(.rank)
    | map(sort_by(.updated) | reverse)
    | add // []
    | .[]
    | [ .state, .provider,
        (if .project == "" then .title else "\(.project) · \(.title)" end),
        (if $env == "" then "" else "\($env)/\(.id)" end) ]
    | @tsv
  ' <<<"$rows_json" 2>/dev/null || true)

	publish t3.counts "$counts" t3.rows "$rows"

	sleep "$tick"
done
