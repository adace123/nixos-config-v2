{
  lib,
  omniwm,
  pkgs,
}:

# The helper programs the bar runs. Each is a `writeShellApplication`, so
# `omniwmctl` and the rest of what it calls come from `runtimeInputs` rather than
# the caller's PATH, and each body is a file beside this one — which is the point:
# `shellcheck` and `shfmt` in pre-commit only ever look at files with a shebang,
# so shell kept in a Nix string is shell nothing reads.
#
# One policy for all of them (see `mkWatcher`): every watcher loops forever and
# treats each external call as fallible, so they run with `nounset` and `pipefail`
# but deliberately *without* `errexit`. One unreadable poll must not end an agent
# — it logs, the next tick retries, and the bar simply keeps the last value.
let
  apps = import ./apps.nix { inherit lib; };

  # The values a script needs from a Nix expression (bundle ids, workspace names,
  # the jobs a log rotation covers), as `key=value` lines it sources. Written out
  # rather than copied into the script so there is still one definition of each.
  configurationFile =
    name: configuration:
    pkgs.writeText "${name}-configuration.sh" (
      lib.concatStringsSep "\n" (
        lib.mapAttrsToList (key: value: "${key}=${lib.escapeShellArg value}") configuration
      )
      + "\n"
    );

  # The one place a watcher's runtime shape is decided: runtime inputs on PATH,
  # no errexit, the sourced configuration, and `publish` when the script pushes
  # bar values. `script` stays a real file so the linters see it.
  mkWatcher =
    {
      name,
      runtimeInputs,
      script,
      configuration ? { },
      publish ? false,
    }:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;

      # `writeShellApplication` runs shellcheck over the assembled script, and the
      # `source` lines below point at store paths it is not asked to follow. These
      # two codes are all that is excluded; the rest of the wrapper is still checked.
      excludeShellChecks = [
        "SC1090"
        "SC1091"
      ];

      # `writeShellApplication`'s default is errexit + nounset + pipefail. These
      # scripts run forever, so errexit would turn one failed poll into a dead
      # agent; the other two are what keep a typo from silently going unnoticed.
      bashOptions = [
        "nounset"
        "pipefail"
      ];

      text = ''
        ${lib.optionalString (configuration != { }) "source ${configurationFile name configuration}"}
        ${lib.optionalString publish "source ${./publish.sh}"}
      ''
      + builtins.readFile script;
    };

  # A loopback HTTP bridge: a widget cannot run a process or open a unix socket, so
  # this answers it over 127.0.0.1 and makes the call. Both bridges refuse a
  # request whose `Host` or `Origin` is not loopback — see the checks in each
  # script — because loopback is reachable from every local process and from any
  # page the browser has open.
  mkBridge =
    {
      name,
      runtimeInputs,
      script,
    }:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      bashOptions = [
        "nounset"
        "pipefail"
      ];
      text = "exec python3 ${script}\n";
    };

  # Battery levels of the connected Bluetooth accessories, for the battery
  # widget's popout. IOKit keeps them as IOPS "Accessory Source" records — the
  # ones `pmset -g accps` and Control Center read — but only
  # `IOPSCopyPowerSourcesByType` lists them, and that symbol is not in any SDK
  # header. The source has the details.
  bluetoothBattery = pkgs.stdenv.mkDerivation {
    pname = "omniwm-bluetooth-battery";
    version = "1.0.0";
    dontUnpack = true;
    buildPhase = ''
      runHook preBuild
      $CC -fobjc-arc -framework Foundation -framework IOKit \
        -o bluetooth-battery ${./bluetooth-battery.m}
      runHook postBuild
    '';
    installPhase = ''
      install -Dm755 bluetooth-battery $out/bin/bluetooth-battery
    '';
  };
in
{
  inherit mkWatcher;

  # Window and display events, reconciled against the rules in apps.nix.
  appWorkspacesHandler = mkWatcher {
    name = "omniwm-app-workspaces";
    runtimeInputs = [
      omniwm
      pkgs.jq
    ];
    script = ./app-workspaces-watcher.sh;
    configuration = apps.reconcileConfiguration;
  };

  # T3 Code's threads that need a person. The watcher reads T3's own state
  # database (its CLI cannot list threads across projects) and pushes counts and
  # rows as OmniShell runtime values over OmniWM's IPC; the widget renders them.
  # See t3-agents/ for the widget.
  #
  # The database is the app's, at ${T3CODE_HOME:-~/.t3}/userdata/statev2.sqlite;
  # the watcher waits for it to appear and reads it read-only.
  t3AgentsWatcher = mkWatcher {
    name = "t3-agents";
    runtimeInputs = [
      omniwm
      pkgs.jq
      pkgs.sqlite
    ];
    script = ./t3-agents-watcher.sh;
    publish = true;
  };

  # Kiri's engine state and running containers. Kiri's own menu bar item is an
  # NSStatusItem inside the app, which macOS has no way to place in another bar,
  # so the watcher polls the daemon's own status endpoints (`/kiri/resources`,
  # `/containers/json`) over its unix socket and pushes them as OmniShell runtime
  # values. The `X-Kiri-Background: 1` header keeps that polling out of Kiri's
  # idle timer, so the VM still sleeps and gives its memory back. See kiri/ for
  # the widget.
  kiriWatcher = mkWatcher {
    name = "omniwm-kiri";
    runtimeInputs = [
      omniwm
      pkgs.curl
      pkgs.jq
    ];
    script = ./kiri-watcher.sh;
    publish = true;
  };

  # Bluetooth accessory batteries. Polls the IOKit helper above and pushes one
  # runtime value, `bluetooth.batteries`, the way every watcher here does —
  # widgets cannot launch processes, and values only live as long as OmniWM.
  bluetoothBatteryWatcher = mkWatcher {
    name = "bluetooth-battery-agent";
    runtimeInputs = [
      omniwm
      bluetoothBattery
    ];
    script = ./bluetooth-battery-watcher.sh;
    publish = true;
  };

  # The stop button in a container row: makes the Docker API call on Kiri's socket
  # (`/containers/<name>/stop`). The widget declares `127.0.0.1` and the approval
  # in `shellPermissions` (see widgets.nix) covers it.
  kiriBridge = mkBridge {
    name = "kiri-bridge";
    runtimeInputs = [ pkgs.python3 ];
    script = ./kiri-bridge.py;
  };

  # Tailscale's login profiles: pushes the current one to the bar and serves a
  # loopback endpoint that switches profiles, because a widget cannot launch a
  # process. `tailscale` comes from nixpkgs and talks to the App Store app's
  # daemon; `omniwmctl` pushes the runtime values the widget reads.
  tailscaleProfiles = mkBridge {
    name = "tailscale-profiles";
    runtimeInputs = [
      omniwm
      pkgs.python3
      pkgs.tailscale
    ];
    script = ./tailscale-bridge.py;
  };
}
