{
  config,
  lib,
  pkgs,
  ...
}:

# The OmniShell bar's repo-owned widgets, its theme and its layout.
#
# A widget has to be declared in four places — the files OmniShell reads, the
# loopback approval OmniWM holds its first request for until it is answered, the
# lane it sits in, and the images copied beside it — so it is one entry in
# `widgets` below and everything else is generated from it. The fourth place, its
# per-widget options, is `shell-widgets.toml`.
let
  shellDir = "${config.xdg.configHome}/omniwm/shell";

  # A dark-only OmniShell palette for the bar: Catppuccin Mocha surfaces, a
  # translucent smoke fill, a hairline border and pill item backgrounds — the
  # sketchybar look in the reference this theme was drawn from. Bundled themes
  # follow macOS's appearance, so the bar would go light on a light desktop; this
  # one carries the same dark colours in both tables.
  shellTheme = "omniwm-dark";

  #   lane     leading | trailing | pinTrailing (the first entry of trailing)
  #   network  POSTs to a loopback bridge, so it needs the approval below
  #   assets   ships images, which have to be copied rather than linked
  widgets = {
    # T3 Code's threads that need a person.
    t3-agents = {
      lane = "pinTrailing";
      assets = true;
    };

    # Forks of the Default style's own copies, in the shell folder because
    # OmniShell looks a widget up there before the style folder:
    #   battery-details  a purple battery icon; its `require("../lib/…")` resolves
    #                    to the style's library folder, which is why it reads like
    #                    the style's own copy
    #   workspaces       the first five workspaces only
    #   weather          a cyan icon
    battery-details = { };
    workspaces = { };
    weather = {
      lane = "leading";
    };

    # The Tailscale login-profile switcher and Kiri's engine state, both of which
    # make their changes through a bridge (see watchers.nix).
    tailscale = {
      lane = "leading";
      network = true;
      assets = true;
    };
    kiri = {
      lane = "trailing";
      network = true;
    };

    # The now-playing player. OmniShell resolves it as the island root named in
    # `island.toml`, so it is not only a bar widget; the bundled `media` widget it
    # replaces is removed from every lane below.
    now-playing = {
      lane = "trailing";
    };
  };

  # Widgets this bar no longer carries: `media` is the bundled one now-playing
  # replaces, `herdr-agents` the retired watcher's.
  retiredWidgets = [
    "media"
    "herdr-agents"
  ];

  widgetNames =
    lane: lib.attrNames (lib.filterAttrs (_: widget: (widget.lane or "") == lane) widgets);
  pinnedWidgets = widgetNames "pinTrailing";

  # The lane lists `deployShell` takes, comma-joined the way it parses them.
  laneList = lane: lib.concatStringsSep "," (widgetNames lane);

  # The files OmniShell reads: every regular file in the widget's folder, so its
  # script and its `settings.toml` are picked up without being listed again.
  #
  # Every entry is forced: home-manager only treats a link that resolves into a
  # `home-manager-files` generation as its own, so a copy left in a widget folder
  # by hand — or by an activation that predates the file's move into this list —
  # aborts the whole switch with "would be clobbered". The declaration is
  # authoritative either way; the files are read-only. OmniShell saves placement
  # and options elsewhere (`shell.toml`, the profile), so a store symlink here is
  # never something the app wants to write.
  widgetFiles = lib.concatMapAttrs (
    name: _:
    lib.mapAttrs' (
      file: _:
      lib.nameValuePair "omniwm/shell/widgets/${name}/${file}" {
        source = ./${name}/${file};
        force = true;
      }
    ) (lib.filterAttrs (_: type: type == "regular") (builtins.readDir ./${name}))
  ) widgets;

  # The images have to be real copies: OmniShell's image lookup
  # (`ShellImage.resolve`) rejects any path whose realpath leaves the widget folder,
  # which every home-manager symlink into /nix/store does. The widget script and
  # settings are read by name and stay links. Rewriting the real files is what the
  # app's image watcher reloads, so an asset change lands without a restart.
  widgetsWithAssets = lib.filterAttrs (_: widget: widget.assets or false) widgets;

  assetFiles = name: lib.filterAttrs (_: type: type == "regular") (builtins.readDir ./${name}/assets);

  # Appends the widgets to the active profile's lanes and pins the profile's theme.
  # The shell layout belongs to OmniWM's GUI (it writes
  # ~/.config/omniwm/shell/shell.toml), so this merges into that file instead of
  # deploying one.
  deployShell = pkgs.writers.writeNu "omniwm-deploy-shell" ./deploy-shell.nu;
in
{
  # A widget that POSTs to a loopback bridge: OmniWM holds its first request as
  # "not approved" until a prompt is answered, and the approval is declared here so
  # it works on the first click. This owns the whole `shellPermissions.widgets`
  # list — an approval the GUI adds for a widget not in `widgets` above has to be
  # added there too, or the next activation drops it.
  programs.omniwm.settings.shellPermissions.widgets = lib.mapAttrsToList (name: _: {
    role = "bar";
    inherit name;
    source = "${shellDir}/widgets/${name}";
    allowed = [ "127.0.0.1" ];
    denied = [ ];
  }) (lib.filterAttrs (_: widget: widget.network or false) widgets);

  # `deployShell` takes exactly one widget to keep at the front of the trailing
  # lane, so a second `pinTrailing` entry would silently win or lose by attribute
  # order.
  assertions = [
    {
      assertion = lib.length pinnedWidgets == 1;
      message = "omniwm: exactly one widget takes `lane = \"pinTrailing\"` (the first entry of the trailing lane); found ${toString (lib.length pinnedWidgets)}.";
    }
  ];

  xdg.configFile = lib.mkIf config.programs.omniwm.enable (
    widgetFiles
    // {
      # The bar's palette. OmniShell looks a theme up by name in `themes/` under the
      # shell folder, then falls back to the bundled ones, so this is read straight
      # out of the store; a theme file is only ever read, never written.
      "omniwm/shell/themes/${shellTheme}.toml".source = ./themes/${shellTheme}.toml;
    }
  );

  home.activation.omniwmWidgetAssets = lib.mkIf config.programs.omniwm.enable (
    lib.hm.dag.entryAfter [ "writeBoundary" "linkGeneration" ] (
      lib.concatStringsSep "\n" (
        lib.mapAttrsToList (
          name: _:
          let
            assetDir = "${shellDir}/widgets/${name}/assets";
          in
          ''
            assetDir=${lib.escapeShellArg assetDir}
            $DRY_RUN_CMD ${pkgs.coreutils}/bin/mkdir -p "$assetDir"
            ${lib.concatStringsSep "\n" (
              lib.mapAttrsToList (file: _: ''
                $DRY_RUN_CMD ${pkgs.coreutils}/bin/rm -f "$assetDir/${file}"
                $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -m 644 ${./${name}/assets/${file}} "$assetDir/${file}"
              '') (assetFiles name)
            )}
          ''
        ) widgetsWithAssets
      )
    )
  );

  # OmniShell saves GUI layout into the same file, so this merges into it rather
  # than owning it: everything else stays as written, and a GUI edit that removes
  # the widgets (or picks another theme) is undone at the next activation. The bar
  # keys are passed because the style layer pins them ahead of both
  # `settings.workspaceBar` and the theme's `[workspaceBar]`; the profile layer is
  # the only one that wins. The app reads the file on launch and watches it
  # afterwards, so it does not need restarting.
  home.activation.omniwmShellLayout = lib.mkIf config.programs.omniwm.enable (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${deployShell} ''${DRY_RUN:+--dry-run} \
        ${lib.escapeShellArg shellDir} ${lib.escapeShellArg (lib.head pinnedWidgets)} \
        ${lib.escapeShellArg shellTheme} --bar-opacity 1.0 --bar-height 28 --item-backgrounds \
        --leading-widgets ${lib.escapeShellArg (laneList "leading")} \
        --trailing-widgets ${lib.escapeShellArg (laneList "trailing")} \
        --remove-widgets ${lib.escapeShellArg (lib.concatStringsSep "," retiredWidgets)} \
        --weather ${lib.escapeShellArg "${./weather.toml}"} \
        --island ${lib.escapeShellArg "${./island.toml}"} \
        --widgets ${lib.escapeShellArg "${./shell-widgets.toml}"}
    ''
  );
}
