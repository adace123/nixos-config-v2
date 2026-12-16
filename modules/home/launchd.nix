{
  config,
  lib,
  ...
}:

# The launchd side of the user's environment.
#
# `launchd.watchers` is the helper below: a job that loops forever, restarts when
# it dies, and logs to `~/Library/Logs`. The activation is about home-manager's own
# agent handling.
let
  agents = lib.filterAttrs (_: agent: agent.enable) config.launchd.agents;

  # The directory home-manager owns (see its `launchd` module): a job loaded from a
  # file in here is one its own unload path can handle.
  plistDir = "${config.home.homeDirectory}/Library/LaunchAgents";

  # `domain label` per enabled agent. `config.Label` is the option home-manager
  # derives the plist and the `launchctl` job from, so a renamed job is covered too.
  agentTable = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (_: agent: "${agent.domain} ${lib.escapeShellArg agent.config.Label}") agents
  );

  logDir = "${config.home.homeDirectory}/Library/Logs";

  # A launchd agent starts with none of the shell's environment. `HOME` is what
  # most tools want; `PATH` covers the ones that reach for a tool by name rather
  # than getting it from `runtimeInputs` — and keeps a watcher that works in a
  # terminal from failing only in launchd.
  defaultWatcherEnvironment = {
    HOME = config.home.homeDirectory;
    PATH = "/etc/profiles/per-user/${config.home.username}/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
  };
in
{
  options.launchd.watchers = lib.mkOption {
    default = { };
    description = ''
      Long-running helpers in the user's launchd session, such as the OmniWM bar's
      watchers. Each entry becomes a `launchd.agents` job that starts at login, is
      restarted when it dies, and logs to {file}`~/Library/Logs/<name>.log`
      ({file}`…err.log` for stderr).

      A watcher need not loop: `keepAlive = false`, `runAtLoad = false` and
      `calendarInterval` make it a scheduled job instead, which is how the log
      rotation runs.

      Every watcher is a loop that never exits on its own, so `KeepAlive` is right
      and `ThrottleInterval` is what keeps a script that dies immediately — a
      missing database, a missing binary — to one restart a minute instead of
      launchd's default ten seconds.
    '';
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Whether this watcher runs.";
          };

          command = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = "ProgramArguments: the binary first, then its arguments.";
          };

          environment = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            description = "Extra EnvironmentVariables, on top of `HOME` and the default `PATH`.";
          };

          keepAlive = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Restart the watcher when it exits.";
          };

          runAtLoad = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Start the watcher when the job is loaded, rather than only on its schedule.";
          };

          calendarInterval = lib.mkOption {
            type = lib.types.nullOr (lib.types.attrsOf lib.types.int);
            default = null;
            example = {
              Hour = 4;
              Minute = 0;
            };
            description = ''
              launchd's `StartCalendarInterval`, for a job that runs on a schedule
              instead of looping. Set `keepAlive = false` and `runAtLoad = false`
              with it.
            '';
          };

          throttleInterval = lib.mkOption {
            type = lib.types.int;
            default = 30;
            description = "Minimum seconds between restarts.";
          };
        };
      }
    );
  };

  config = {
    launchd.agents = lib.mapAttrs' (
      name: watcher:
      lib.nameValuePair name {
        inherit (watcher) enable;
        config = {
          ProgramArguments = watcher.command;
          EnvironmentVariables = defaultWatcherEnvironment // watcher.environment;
          KeepAlive = watcher.keepAlive;
          RunAtLoad = watcher.runAtLoad;
          ThrottleInterval = watcher.throttleInterval;
          StandardOutPath = "${logDir}/${name}.log";
          StandardErrorPath = "${logDir}/${name}.err.log";
        }
        // lib.optionalAttrs (watcher.calendarInterval != null) {
          StartCalendarInterval = watcher.calendarInterval;
        };
      }
    ) config.launchd.watchers;

    # home-manager's `setupLaunchAgents` only boots an agent out when its plist is
    # already installed in `~/Library/LaunchAgents`. For a job whose label is loaded
    # from anywhere else — a manual `launchctl bootstrap` of a store plist while
    # developing one, or a job left over from an older experiment — it therefore
    # goes straight to `launchctl bootstrap`, which answers `Bootstrap failed: 5:
    # Input/output error` and aborts the whole switch. Unload those jobs first so
    # every activation bootstraps from the plist home-manager is about to install.
    home.activation.launchdAdoptAgents = lib.mkIf config.launchd.enable (
      lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
        # `launchctl print` reports the plist a job was bootstrapped from; a path
        # outside home-manager's directory is exactly the case its activation
        # cannot recover from. An unloaded job makes `print` fail, so skip it.
        while read -r domain label; do
          domain="$domain/$UID"

          if ! info=$(/bin/launchctl print "$domain/$label" 2>/dev/null); then
            continue
          fi

          loaded=$(printf '%s\n' "$info" | sed -n 's/^[[:space:]]*path = //p' | head -n 1)
          if [[ -z "$loaded" || "$loaded" == "${plistDir}/$label.plist" ]]; then
            continue
          fi

          warnEcho "Unloading agent '$domain/$label', which is loaded from '$loaded'"
          $DRY_RUN_CMD /bin/launchctl bootout "$domain/$label" \
            || warnEcho "Failed to unload '$domain/$label'"
        done <<'AGENTS'
        ${agentTable}
        AGENTS
      ''
    );
  };
}
