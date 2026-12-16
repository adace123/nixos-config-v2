{
  config,
  pkgs,
  lib,
  ...
}:
# Back Home Assistant (and, via ring-mqtt.nix's `mkAfter`, ring-mqtt's two
# JSON files) up to Cloudflare R2 under the `coruscant` repository path.
#
# HA is stopped for the copy so the SQLite database and the container's state
# are consistent, and a trap brings it straight back — the outage is the ~2s
# class, in the same boot-stampede-safe ordering as the other heavy oneshots
# (see common.nix).
#
# Unlike the dathomir jobs this one does not `restic init`: the repository
# predates the shared factory and is verified by the freshness automation, so a
# missing repository should fail loudly rather than be silently created empty.
(import ../restic-backup.nix { inherit config pkgs lib; }).mkRestic {
  name = "home-assistant";
  description = "Back up Home Assistant to Cloudflare R2 with Restic";
  checkDescription = "Verify the Home Assistant Restic repository";
  repository = "coruscant";
  tag = "home-assistant";
  paths = [ "/var/lib/hass" ];
  excludes = [
    "/var/lib/hass/deps"
    "/var/lib/hass/logs"
    "/var/lib/hass/tts"
  ];
  stopUnit = "podman-home-assistant.service";
  init = false;
  # Serialised behind the other heavy oneshots and off a bogus clock: see the
  # stampede note in common.nix. This job stops HA to snapshot it consistently,
  # so it must not start while nix-gc or an image update is hammering the same
  # disk. The bounded retry-lock (5m, in the generated script) is load-bearing
  # too: the check job can hold the exclusive lock, and after a boot the clock
  # step makes both timers elapse at once — RandomizedDelaySec does not separate
  # catch-up runs — so without it the backup lost the race and failed outright
  # (coruscant, 2026-10-23). Bounded so HA is not left stopped for long.
  wants = [ "time-sync.target" ];
  after = [
    "time-sync.target"
    "podman-auto-update.service"
  ];
  checkWants = [ "time-sync.target" ];
  # After the backup so the two cannot collide on the repository lock.
  checkAfter = [
    "time-sync.target"
    "home-assistant-restic-backup.service"
  ];
  retryLock = "5m";
  checkRetryLock = "15m";
  backupSchedule = "*-*-* 03:30:00";
  checkSchedule = "Sun *-*-* 04:30:00";
  backupServiceConfig = {
    # Stamp success only after every ExecStart step (the HA snapshot, the
    # prune, and ring-mqtt's appended `restic backup` via mkAfter) exited 0.
    # sensor.ha_backup_last_success reads this file inside /config; nothing
    # else advances it, so a skipped or failed run leaves it stale and the
    # backup-freshness automation pages. Writes into /var/lib/hass (mounted
    # into the container as /config) because the sensor runs in the container.
    ExecStartPost = pkgs.writeShellScript "home-assistant-backup-stamp" ''
      ${pkgs.coreutils}/bin/date -u +%Y-%m-%dT%H:%M:%SZ > /var/lib/hass/.backup-status
      ${pkgs.coreutils}/bin/chown hass:hass /var/lib/hass/.backup-status
    '';
  };
}
