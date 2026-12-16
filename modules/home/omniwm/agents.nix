{
  config,
  lib,
  pkgs,
  ...
}:

# The launchd agents behind the bar: one per watcher in watchers.nix, registered
# through `launchd.watchers` (modules/home/launchd.nix) so the restart policy, the
# log paths and the environment are decided once instead of six times.
let
  cfg = config.programs.omniwm;

  watchers = import ./watchers.nix {
    inherit lib pkgs;
    omniwm = cfg.package;
  };

  # The jobs that write a log. Kept separate from the attribute set below because
  # the log rotation is generated from this list, and reading it back out of
  # `config.launchd.watchers` would be a recursion on the entry being defined.
  jobs = {
    # The reconcile runs on both directions of the TV: `display-changed` fires as the
    # TV is adopted or dropped, `windows-changed` catches a Dia or Ghostty window
    # that opens (or lands) somewhere else. The initial snapshots (no
    # `--no-send-initial`) reconcile once at login, and `--reconnect` rides out an
    # OmniWM restart. KeepAlive covers the window before OmniWM's own agent has its
    # IPC server up; the launchd module wraps ProgramArguments in
    # `wait4path /nix/store`, so this does not race the store mount either.
    omniwm-app-workspaces.command = [
      "${cfg.package}/bin/omniwmctl"
      "watch"
      "display-changed,windows-changed"
      "--reconnect"
      "--exec"
      "${watchers.appWorkspacesHandler}/bin/omniwm-app-workspaces"
    ];

    # T3 Code attention: polls the app's state database and pushes the counts the
    # widget reads. The watcher waits for the database and retries IPC while T3 Code
    # or OmniWM is not up yet.
    t3-agents.command = [ "${watchers.t3AgentsWatcher}/bin/t3-agents" ];

    # Kiri's engine state and containers, and the bridge behind its stop buttons.
    # Kiri's own daemon answers the endpoints, so nothing here waits for it — an
    # unreachable socket just hides the bar item until the next tick.
    kiri-watcher.command = [ "${watchers.kiriWatcher}/bin/omniwm-kiri" ];
    kiri-bridge.command = [ "${watchers.kiriBridge}/bin/kiri-bridge" ];

    # Bluetooth accessory batteries, for the battery widget's popout.
    bluetooth-battery.command = [ "${watchers.bluetoothBatteryWatcher}/bin/bluetooth-battery-agent" ];

    # Tailscale login profiles: the current one in the bar, and the bridge the
    # widget switches through.
    tailscale-profiles.command = [ "${watchers.tailscaleProfiles}/bin/tailscale-profiles" ];
  };

  logRotation = watchers.mkWatcher {
    name = "log-rotation";
    runtimeInputs = [ pkgs.coreutils ];
    script = ./log-rotation.sh;
    configuration.OMNIWM_LOG_AGENTS = lib.concatStringsSep " " (lib.attrNames jobs);
  };
in
{
  launchd.watchers = lib.mkIf cfg.enable (
    jobs
    // {
      # Daily, and not a watcher: bound the logs the jobs above write. Truncating
      # alone would leave each process writing at its old offset — launchd opened the
      # file once — so this truncates and then has launchd start the job again.
      log-rotation = {
        command = [ "${logRotation}/bin/log-rotation" ];
        keepAlive = false;
        runAtLoad = false;
        calendarInterval = {
          Hour = 4;
          Minute = 0;
        };
      };
    }
  );
}
