# Verify every dathomir restic job has succeeded within the last 26 hours.
#
# Runs daily at 06:00 PT (after the 03:30-04:30 backup window). Exits non-zero
# if any stamp file is missing or stale so Beszel's SystemdFailed alert fires.
{ pkgs, ... }:
let
  jobs = [
    "beszel-hub"
    "gatus"
    "open-knowledge"
    "audiobookshelf"
    "t3code"
  ];
  maxAgeSeconds = 26 * 3600;
in
{
  systemd.services.dathomir-backup-freshness = {
    description = "Verify dathomir restic backups completed within 26 hours";
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      User = "root";
    };
    script = ''
      set -euo pipefail
      now="$(date -u +%s)"
      failed=0
      for job in ${toString jobs}; do
        stamp="/var/lib/restic-status/$job"
        if [ ! -s "$stamp" ]; then
          echo "MISSING: $job ($stamp does not exist)" >&2
          failed=1
          continue
        fi
        last="$(cat "$stamp")"
        age=$((now - last))
        if [ "$age" -gt ${toString maxAgeSeconds} ]; then
          echo "STALE: $job last succeeded $((age / 3600))h ago" >&2
          failed=1
        else
          echo "OK: $job succeeded $((age / 3600))h ago"
        fi
      done
      exit "$failed"
    '';
  };

  systemd.timers.dathomir-backup-freshness = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 06:00:00";
      Persistent = false;
      Unit = "dathomir-backup-freshness.service";
    };
  };
}
