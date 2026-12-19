{
  config,
  pkgs,
  lib,
  ...
}:
# Back the beszel hub's PocketBase data up to Cloudflare R2, in the same bucket
# the Home Assistant snapshots use but under its own repository path.
#
# The hub holds state nothing else can rebuild: users, notification channels,
# alert rules and thresholds, history, and the ed25519 host keypair every agent
# verifies. None of it lives in git — the alert rules are UI objects — so before
# this module the VPS had no backup at all and losing the instance lost the whole
# monitoring setup with it.
#
# The hub is stopped for the copy: PocketBase keeps SQLite in WAL mode, and only a
# clean shutdown checkpoints the WAL into a consistent data.db. It is a ~2 second
# outage, scheduled away from the Home Assistant job on coruscant (03:30).
#
# Cost of this design: dathomir now holds the R2 credentials, which are scoped to
# the bucket rather than to a repository path, so a rooted VPS could delete the
# Home Assistant snapshots too. That is the price of not keeping the backup off
# the machine that needs restoring; the follow-up is a separate bucket and token
# for this repository, which is a Cloudflare-side change.
let
  cfg = config.services.beszel.hub;
  # DynamicUser + StateDirectory relocates the state dir under /var/lib/private;
  # dataDir itself is the symlink user-facing code sees. Back up the real path.
  stateDir = "${dirOf cfg.dataDir}/private/${baseNameOf cfg.dataDir}";
in
(import ./restic-backup.nix { inherit config pkgs lib; }).mkRestic {
  name = "beszel-hub";
  description = "Back up the beszel hub to Cloudflare R2 with Restic";
  checkDescription = "Verify the beszel hub Restic repository";
  repository = "dathomir";
  tag = "beszel-hub";
  paths = [ stateDir ];
  stopUnit = "beszel-hub.service";
  # --retry-lock (in the generated script) is load-bearing here: the weekly check
  # holds an exclusive lock, and a VPS without an RTC can fire both at once after
  # a clock step.
  #
  # The first deploy hit the missing-repository case (dathomir, 2026-10-25:
  # "Fatal: repository does not exist"), which is why the job creates the
  # repository itself on first run.
  backupSchedule = "*-*-* 03:45:00";
  checkSchedule = "Sun *-*-* 05:00:00";
  stampFile = "/var/lib/restic-status/beszel-hub";
}
