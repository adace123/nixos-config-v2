{ config, pkgs, ... }:
{
  sops.secrets = {
    cloudflare-access-key-id = {
      sopsFile = ../../../secrets/cloudflare.yaml;
    };
    cloudflare-bucket-name = {
      sopsFile = ../../../secrets/cloudflare.yaml;
    };
    cloudflare-endpoint = {
      sopsFile = ../../../secrets/cloudflare.yaml;
    };
    cloudflare-secret-access-key = {
      sopsFile = ../../../secrets/cloudflare.yaml;
    };
    restic-password = {
      sopsFile = ../../../secrets/cloudflare.yaml;
    };
  };

  sops.templates."restic-home-assistant.env" = {
    content = ''
      AWS_ACCESS_KEY_ID=${config.sops.placeholder.cloudflare-access-key-id}
      AWS_SECRET_ACCESS_KEY=${config.sops.placeholder.cloudflare-secret-access-key}
      AWS_DEFAULT_REGION=auto
      RESTIC_REPOSITORY=s3:${config.sops.placeholder.cloudflare-endpoint}/${config.sops.placeholder.cloudflare-bucket-name}/coruscant
      RESTIC_PASSWORD_FILE=${config.sops.secrets.restic-password.path}
    '';
    mode = "0400";
  };

  systemd.services.home-assistant-restic-backup = {
    description = "Back up Home Assistant to Cloudflare R2 with Restic";
    wants = [
      "network-online.target"
      "time-sync.target"
    ];
    # Serialised behind the other heavy oneshots and off a bogus clock: see the
    # stampede note in common.nix. This job stops HA to snapshot it consistently, so
    # it must not start while nix-gc or an image update is hammering the same disk.
    after = [
      "network-online.target"
      "time-sync.target"
      "podman-auto-update.service"
    ];
    path = [
      pkgs.restic
      pkgs.systemd
    ];
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      EnvironmentFile = config.sops.templates."restic-home-assistant.env".path;
      CacheDirectory = "restic-home-assistant";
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
    script = ''
      set -euo pipefail

      systemctl stop podman-home-assistant.service
      trap 'systemctl start podman-home-assistant.service' EXIT

      # --retry-lock: the check job can hold the exclusive lock, and after a boot
      # the clock step makes both timers elapse at once (RandomizedDelaySec does
      # not separate catch-up runs), so without this the backup lost the race and
      # failed outright (coruscant, 2026-10-23). Bounded so HA is not left stopped
      # for long.
      restic -o s3.bucket-lookup=path --retry-lock 5m backup /var/lib/hass \
        --tag home-assistant \
        --exclude=/var/lib/hass/deps \
        --exclude=/var/lib/hass/logs \
        --exclude=/var/lib/hass/tts

      restic -o s3.bucket-lookup=path --retry-lock 5m forget \
        --tag home-assistant \
        --keep-daily 14 \
        --keep-weekly 8 \
        --keep-monthly 6 \
        --prune
    '';
  };

  systemd.timers.home-assistant-restic-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 03:30:00";
      Persistent = true;
      RandomizedDelaySec = "15m";
    };
  };

  systemd.services.home-assistant-restic-check = {
    description = "Verify the Home Assistant Restic repository";
    wants = [
      "network-online.target"
      "time-sync.target"
    ];
    # After the backup so the two cannot collide on the repository lock.
    after = [
      "network-online.target"
      "time-sync.target"
      "home-assistant-restic-backup.service"
    ];
    path = [ pkgs.restic ];
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      EnvironmentFile = config.sops.templates."restic-home-assistant.env".path;
      CacheDirectory = "restic-home-assistant";
    };
    script = ''
      set -euo pipefail
      # Waits rather than failing if a backup holds the lock.
      restic -o s3.bucket-lookup=path --retry-lock 15m check
    '';
  };

  systemd.timers.home-assistant-restic-check = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun *-*-* 04:30:00";
      Persistent = true;
      RandomizedDelaySec = "30m";
    };
  };
}
