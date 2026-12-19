{
  config,
  pkgs,
  lib,
  ...
}:
# Back the OpenKnowledge project up to Cloudflare R2, same pattern as
# gatus-restic.nix: same bucket (`dathomir` repository path), own tag.
#
# What is worth restoring is the whole state directory: the notes clone (with
# its history) and the server's own state under .ok/ — publish metadata, sync
# bookkeeping and the edit-history repo at .git/ok. Everything declarative
# (this unit, the Caddy vhost, the package) lives in Nix.
#
# Stopping the service gives a consistent git repository and a quiesced state
# dir; the trap restarts it even when the backup fails. Same outage class as
# the other two jobs, different window (04:15).
(import ./restic-backup.nix { inherit config pkgs lib; }).mkRestic {
  name = "open-knowledge";
  description = "Back up the OpenKnowledge project to Cloudflare R2 with Restic";
  checkDescription = "Verify the OpenKnowledge project's Restic repository";
  repository = "dathomir";
  tag = "open-knowledge";
  paths = [ "/var/lib/open-knowledge" ];
  stopUnit = "open-knowledge.service";
  backupSchedule = "*-*-* 04:15:00";
  checkSchedule = "Sun *-*-* 06:00:00";
  stampFile = "/var/lib/restic-status/open-knowledge";
}
