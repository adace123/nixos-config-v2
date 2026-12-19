{
  config,
  pkgs,
  lib,
  ...
}:
# Back Audiobookshelf up to Cloudflare R2, same pattern as
# gatus-restic.nix / open-knowledge-restic.nix: same bucket (`dathomir`
# repository path), own tag.
#
# What is worth restoring is everything in the state directory: the SQLite
# database (users, libraries, progress), metadata, and the MP3s under
# podcasts/ and audiobooks/. Everything declarative (this unit, the Caddy
# vhost, the service itself) lives in Nix.
#
# Two snapshots per run, because only part of that needs quiescing:
#
#   - config/ and metadata/ hold the SQLite database and its index. The
#     service is stopped for exactly this copy — seconds, like the other
#     jobs — and the trap restarts it even when the backup fails.
#   - The media directories are append-only between uploads, so they are
#     copied with the service running. Stopping it for the whole upload
#     would take the podcast server offline for as long as new episodes
#     take to reach R2.
#
# Both snapshots carry the `audiobookshelf` tag so one retention policy
# covers them; restore needs both. The repository grows with the library —
# if it ever gets large, revisit whether media belongs in the backup or only
# the database does.
(import ./restic-backup.nix { inherit config pkgs lib; }).mkRestic {
  name = "audiobookshelf";
  description = "Back up Audiobookshelf to Cloudflare R2 with Restic";
  checkDescription = "Verify the Audiobookshelf Restic repository";
  repository = "dathomir";
  tag = "audiobookshelf";
  backupSchedule = "*-*-* 04:30:00";
  checkSchedule = "Sun *-*-* 06:30:00";
  stampFile = "/var/lib/restic-status/audiobookshelf";
  backupScript = ''
    set -euo pipefail

    systemctl stop audiobookshelf.service
    trap 'systemctl start audiobookshelf.service' EXIT

    if ! restic -o s3.bucket-lookup=path cat config >/dev/null 2>&1; then
      restic -o s3.bucket-lookup=path init
    fi

    e=0
    # Database and metadata: the only part that needs a stopped service.
    restic -o s3.bucket-lookup=path --retry-lock 10m backup \
      /var/lib/audiobookshelf/config \
      /var/lib/audiobookshelf/metadata \
      --tag audiobookshelf || e=$?

    # Back up whether or not the first pass succeeded, and don't leave the
    # server down: an upload fault must not cost the media copy or the site.
    systemctl start audiobookshelf.service
    trap - EXIT

    # Media: append-only between uploads, so the service stays up.
    restic -o s3.bucket-lookup=path --retry-lock 10m backup \
      /var/lib/audiobookshelf/podcasts \
      /var/lib/audiobookshelf/audiobooks \
      --tag audiobookshelf || e=$?

    restic -o s3.bucket-lookup=path --retry-lock 10m forget \
      --tag audiobookshelf \
      --keep-daily 14 \
      --keep-weekly 8 \
      --keep-monthly 6 \
      --prune

    exit "$e"
  '';
}
