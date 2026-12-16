{ inputs, ... }:

# OmniWM — a macOS tiling window manager with Niri-style scrolling columns.
# Replaces AeroSpace (see the Window Management section of docs/darwin.md).
#
# A widget at a time, this grew past one file, so:
#
#   settings.nix   OmniWM's settings.toml — layouts, gaps, hotkeys, app rules
#   apps.nix       plain data: which app belongs on which workspace
#   widgets.nix    the OmniShell bar — widget files, approvals, lanes, theme
#   watchers.nix   the helper programs the bar runs, one .sh or .py each
#   agents.nix     the launchd jobs that keep those watchers running
#
# `inputs.omniwm.homeManagerModules.default` brings in `programs.omniwm` with the
# packaged app, the settings merge and the app's own launchd agent. It is
# deliberately the only source of the package: the settings schema and the binary
# come from the same version, which is what `settings.nix` relies on.
{
  imports = [
    inputs.omniwm.homeManagerModules.default
    ./settings.nix
    ./widgets.nix
    ./agents.nix
  ];
}
