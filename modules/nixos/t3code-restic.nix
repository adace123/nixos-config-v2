{
  config,
  pkgs,
  ...
}:
# Back T3 Code's user data up to Cloudflare R2 — same bucket, repository path
# and tag pattern as the other dathomir restic jobs (gatus, open-knowledge).
#
# What this holds is the part of a T3 host that cannot be recreated: the
# projects, threads, messages and attachments in `userdata/`. Worktrees
# (`~/.t3/worktrees`), caches, the downloaded runtime and the provider CLIs'
# own state (`~/.pi`, `~/.claude`) are all either recreatable or someone else's
# to back up, so they are out of scope.
#
# Unlike Gatus and the hub, the service cannot be stopped for a consistent copy:
# agents and their turns run for hours, and stopping them loses work rather than
# saving it. Instead the SQLite database is snapshotted with its own `.backup`,
# which is safe against a live writer, and the rest of `userdata` is copied as
# plain files. Copying the database file itself would risk pairing it with a
# mismatched `-wal`.
{
  sops.secrets = {
    cloudflare-access-key-id.sopsFile = ../../secrets/cloudflare.yaml;
    cloudflare-bucket-name.sopsFile = ../../secrets/cloudflare.yaml;
    cloudflare-endpoint.sopsFile = ../../secrets/cloudflare.yaml;
    cloudflare-secret-access-key.sopsFile = ../../secrets/cloudflare.yaml;
    restic-password.sopsFile = ../../secrets/cloudflare.yaml;
  };

  sops.templates."restic-t3code.env" = {
    content = ''
      AWS_ACCESS_KEY_ID=${config.sops.placeholder.cloudflare-access-key-id}
      AWS_SECRET_ACCESS_KEY=${config.sops.placeholder.cloudflare-secret-access-key}
      AWS_DEFAULT_REGION=auto
      RESTIC_REPOSITORY=s3:${config.sops.placeholder.cloudflare-endpoint}/${config.sops.placeholder.cloudflare-bucket-name}/dathomir
      RESTIC_PASSWORD_FILE=${config.sops.secrets.restic-password.path}
    '';
    mode = "0400";
  };

  systemd.services.t3code-restic-backup = {
    description = "Back up T3 Code user data to Cloudflare R2 with Restic";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [
      pkgs.restic
      pkgs.sqlite
      pkgs.coreutils
      pkgs.findutils
    ];
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      EnvironmentFile = config.sops.templates."restic-t3code.env".path;
      CacheDirectory = "restic-t3code";
      # Staging copy; /var/lib, cleared at the start of every run.
      StateDirectory = "t3code-backup";
    };
    script = ''
      set -euo pipefail

      src=/home/nixos/.t3/userdata
      stage=/var/lib/t3code-backup

      if [ ! -d "$src" ]; then
        echo "no $src yet; nothing to back up"
        exit 0
      fi

      rm -rf "$stage"
      mkdir -p "$stage"

      # Everything except the live database and its sidecars, which are handled
      # below: a plain copy of the three can catch them mid-checkpoint.
      (
        cd "$src"
        find . -mindepth 1 -maxdepth 1 ! -name 'statev2.sqlite*' -exec cp -a {} "$stage/" \;
      )

      # Consistent snapshot through SQLite itself; the server keeps writing.
      sqlite3 -readonly "$src/statev2.sqlite" ".backup '$stage/statev2.sqlite'"

      if ! restic -o s3.bucket-lookup=path cat config >/dev/null 2>&1; then
        restic -o s3.bucket-lookup=path init
      fi

      restic -o s3.bucket-lookup=path --retry-lock 10m backup "$stage" \
        --tag t3code

      restic -o s3.bucket-lookup=path --retry-lock 10m forget \
        --tag t3code \
        --keep-daily 14 \
        --keep-weekly 8 \
        --keep-monthly 6 \
        --prune
    '';
  };

  systemd.timers.t3code-restic-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # Off the other jobs' windows (03:30), and the locks outlast an overlap.
      OnCalendar = "*-*-* 03:30:00";
      Persistent = true;
      RandomizedDelaySec = "15m";
    };
  };
}
