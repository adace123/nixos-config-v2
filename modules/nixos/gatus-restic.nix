{
  config,
  pkgs,
  lib,
  ...
}:
# Back Gatus's SQLite history up to Cloudflare R2, same pattern as
# beszel-hub-restic.nix: same bucket (`dathomir` repository path), own tag.
#
# Only history lives here — monitors and alerting are declarative in
# gatus.nix, so a restore only recovers uptime graphs, not config.
# Gatus writes WAL-mode SQLite like the hub, so stop it for a consistent copy.
# Same ~2s outage class, different window (04:00).
(import ./restic-backup.nix { inherit config pkgs lib; }).mkRestic {
  name = "gatus";
  description = "Back up Gatus history to Cloudflare R2 with Restic";
  checkDescription = "Verify the Gatus Restic repository";
  repository = "dathomir";
  tag = "gatus";
  paths = [ "/var/lib/gatus" ];
  stopUnit = "gatus.service";
  backupSchedule = "*-*-* 04:00:00";
  checkSchedule = "Sun *-*-* 05:30:00";
  stampFile = "/var/lib/restic-status/gatus";
}
