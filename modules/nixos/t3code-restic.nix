{
  config,
  pkgs,
  lib,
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
(import ./restic-backup.nix { inherit config pkgs lib; }).mkRestic {
  name = "t3code";
  description = "Back up T3 Code user data to Cloudflare R2 with Restic";
  repository = "dathomir";
  tag = "t3code";
  backupSchedule = "*-*-* 03:30:00";
  stampFile = "/var/lib/restic-status/t3code";
  # The live database is only ever copied through SQLite's `.backup`, so the
  # job needs the sqlite CLI and coreutils/findutils for the file copy — not
  # just restic.
  pathPackages = [
    pkgs.restic
    pkgs.sqlite
    pkgs.coreutils
    pkgs.findutils
  ];
  # No weekly `check`: the repository is shared and verified by the other jobs.
  check = false;
  backupServiceConfig = {
    # Staging copy; /var/lib, cleared at the start of every run.
    StateDirectory = "t3code-backup";
  };
  backupScript = ''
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
}
