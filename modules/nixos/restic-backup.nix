# Factory for the restic → Cloudflare R2 backup jobs.
#
# Every job is the same shape: a sops template that renders the R2 credentials
# and the repository URL, a oneshot backup service with a matching timer, and —
# unless it opts out — a weekly `restic check` service and timer. What actually
# differs per job is only its data: what to back up, which unit to stop around
# the copy, and when to run.
#
# The per-job modules (`gatus-restic.nix`, `beszel-hub-restic.nix`, …) each
# import this file and call `mkRestic`, so the shared scaffolding lives in one
# place and a job module is its data plus the comments explaining why that
# data is what it is.
{
  config,
  pkgs,
  lib,
}:
let
  cloudflareSopsFile = ../../secrets/cloudflare.yaml;

  # The R2 credentials are declared by every job module; identical definitions
  # merge (`sopsFile` is an equal-merge option), so a host running several jobs
  # declares them once per module without conflict.
  sopsSecrets = {
    cloudflare-access-key-id.sopsFile = cloudflareSopsFile;
    cloudflare-bucket-name.sopsFile = cloudflareSopsFile;
    cloudflare-endpoint.sopsFile = cloudflareSopsFile;
    cloudflare-secret-access-key.sopsFile = cloudflareSopsFile;
    restic-password.sopsFile = cloudflareSopsFile;
  };

  # restic talks to R2 over the S3 API, which needs path-style bucket
  # addressing for a bucket that is not a subdomain.
  resticCmd = "restic -o s3.bucket-lookup=path";

  # Render a command with its leading argument on the command line and one
  # argument group per continuation line, `\`-continued: the shape the jobs
  # already used, and the one that keeps a long path list readable.
  renderArgs =
    first: lead: args:
    let
      firstLine = if lead == "" then "${first} \\" else "${first} ${lead} \\";
    in
    lib.concatStringsSep "\n" (
      [ firstLine ] ++ (map (a: "  ${a} \\") (lib.init args)) ++ [ "  ${lib.last args}" ]
    );

  retention = [
    "--keep-daily 14"
    "--keep-weekly 8"
    "--keep-monthly 6"
    "--prune"
  ];

  # Build the sops template, the backup service + timer, and (with `check = true`)
  # the verify service + timer for one job. Returns a module body, so a job
  # module is just the call plus its comments.
  mkRestic =
    {
      name,
      description,
      # Bucket repository path under the R2 bucket, e.g. "dathomir".
      repository,
      tag,
      paths ? [ ],
      backupSchedule,
      checkDescription ? null,
      checkSchedule ? null,
      excludes ? [ ],
      # Service to stop for a consistent copy; restarted by a trap even when the
      # backup fails.
      stopUnit ? null,
      # Create the repository on first run (`restic init`) if it does not exist.
      init ? true,
      check ? true,
      retryLock ? "10m",
      checkRetryLock ? "20m",
      # Full backup script override for the jobs that cannot be expressed as
      # stop → backup → forget (the two-snapshot Audiobookshelf job, the staged
      # T3 snapshot).
      backupScript ? null,
      wants ? [ ],
      after ? [ ],
      checkWants ? [ ],
      checkAfter ? [ ],
      pathPackages ? [
        pkgs.restic
        pkgs.systemd
      ],
      checkPathPackages ? [ pkgs.restic ],
      # Optional file updated with the UTC completion timestamp on success, for
      # external freshness checks.
      stampFile ? null,
      backupServiceConfig ? { },
    }:
    let
      envFile = config.sops.templates."restic-${name}.env".path;

      detectRepository = ''
        # A fresh bucket path has no repository yet, and restic refuses to back
        # up into one. Create it on first run so a rebuilt host does not stall on
        # a manual `restic init` instead of backing itself up.
        if ! ${resticCmd} cat config >/dev/null 2>&1; then
          ${resticCmd} init
        fi
      '';

      backupLead = lib.concatStringsSep " " paths;

      backupArgs = [ "--tag ${tag}" ] ++ map (e: "--exclude=${e}") excludes;

      forgetArgs = [ "--tag ${tag}" ] ++ retention;

      defaultScript = ''
        set -euo pipefail

        ${lib.optionalString (stopUnit != null) ''
          # The unit must come back even when the backup fails, so the restart is
          # a trap rather than the next command.
          systemctl stop ${stopUnit}
          trap 'systemctl start ${stopUnit}' EXIT
        ''}
        ${lib.optionalString init detectRepository}
        ${renderArgs "${resticCmd} --retry-lock ${retryLock} backup" backupLead backupArgs}

        ${renderArgs "${resticCmd} --retry-lock ${retryLock} forget" "" forgetArgs}
      '';

      baseServiceConfig = {
        Type = "oneshot";
        User = "root";
        EnvironmentFile = envFile;
        CacheDirectory = "restic-${name}";
      };

      stampServiceConfig = lib.optionalAttrs (stampFile != null) {
        ExecStartPost = pkgs.writeShellScript "${name}-backup-stamp" ''
          ${pkgs.coreutils}/bin/mkdir -p "${dirOf stampFile}"
          ${pkgs.coreutils}/bin/date -u +%s > "${stampFile}"
        '';
      };

      serviceScript = if backupScript == null then defaultScript else backupScript;
    in
    {
      sops = {
        secrets = sopsSecrets;

        templates."restic-${name}.env" = {
          content = ''
            AWS_ACCESS_KEY_ID=${config.sops.placeholder.cloudflare-access-key-id}
            AWS_SECRET_ACCESS_KEY=${config.sops.placeholder.cloudflare-secret-access-key}
            AWS_DEFAULT_REGION=auto
            RESTIC_REPOSITORY=s3:${config.sops.placeholder.cloudflare-endpoint}/${config.sops.placeholder.cloudflare-bucket-name}/${repository}
            RESTIC_PASSWORD_FILE=${config.sops.secrets.restic-password.path}
          '';
          mode = "0400";
        };
      };

      systemd = {
        services = {
          "${name}-restic-backup" = {
            inherit description;
            wants = [ "network-online.target" ] ++ wants;
            after = [ "network-online.target" ] ++ after;
            path = pathPackages;
            serviceConfig = baseServiceConfig // stampServiceConfig // backupServiceConfig;
            script = serviceScript;
          };
        }
        // lib.optionalAttrs check {
          "${name}-restic-check" = {
            description = checkDescription;
            wants = [ "network-online.target" ] ++ checkWants;
            after = [ "network-online.target" ] ++ checkAfter;
            path = checkPathPackages;
            serviceConfig = baseServiceConfig;
            script = ''
              set -euo pipefail
              # Waits rather than failing if a backup holds the lock.
              ${resticCmd} --retry-lock ${checkRetryLock} check
            '';
          };
        };

        timers = {
          "${name}-restic-backup" = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = backupSchedule;
              Persistent = true;
              RandomizedDelaySec = "15m";
            };
          };
        }
        // lib.optionalAttrs check {
          "${name}-restic-check" = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = checkSchedule;
              Persistent = true;
              RandomizedDelaySec = "30m";
            };
          };
        };
      };
    };
in
{
  inherit mkRestic;
}
