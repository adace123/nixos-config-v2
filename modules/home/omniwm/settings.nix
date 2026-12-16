{
  inputs,
  lib,
  ...
}:

# OmniWM's settings.toml, apart from the widget approvals — those belong to the
# widget table in widgets.nix, and a top-level settings key is owned by exactly one
# file because OmniWM's settings merge per key rather than per value.
#
# The module imported in default.nix is *not* the one home-manager ships. OmniWM
# rejects any `settings.toml` that is not its complete schema, and the stock module
# writes exactly the attrset it is given, so partial settings there are silently
# dropped at runtime. `inputs.omniwm.homeManagerModules.default` deep-merges these
# settings over a full defaults file generated from the *packaged* version, merges
# `hotkeys` per id, and fails evaluation on an id that version does not know —
# turning that silent rejection into a build error. It also means the settings
# schema and the binary are never allowed to drift, which is why nothing here pins
# a package.
#
# Consequences worth knowing:
#   * Every key set here is owned by this file. OmniWM rewrites settings.toml from
#     its GUI, and the module deploys a writable copy that is regenerated whenever
#     the values differ, so GUI edits to these keys do not stick.
#   * Display-dependent settings (`preserveSettings` at the bottom) are taken from
#     the live file instead, because a committed display UUID would be wrong on the
#     next desk or monitor.
let
  omniwmLib = inputs.omniwm.lib;
  apps = import ./apps.nix { inherit lib; };
in
{
  programs.omniwm = {
    enable = true;

    # Nix owns the binary, so OmniWM's own update check has nothing to do and only
    # reports versions this system will never run. The layout stays Niri —
    # scrolling columns, rather than the tiles/accordion pair AeroSpace had.
    settings.general = {
      updateChecksEnabled = false;
      defaultLayoutType = "niri";

      # `omniwmctl` talks to OmniWM over a same-user Unix socket. The watchers and
      # bridges in watchers.nix are callers. Off by default.
      ipcEnabled = true;
    };

    # AeroSpace's gap geometry: 8pt between windows, 8pt at every screen edge —
    # except the top. OmniWM ships 16pt inner gaps and no outer gaps.
    #
    # `outer.top` is 10 rather than 8 because the workspace bar is reserved but the
    # 8pt outer plus 8pt inner gap left only 16pt of clear space under a 24pt bar,
    # which reads as the window touching it. 10pt gives 18pt under the bar; the
    # other three edges stay at AeroSpace's 8.
    #
    # `fullscreenUsesOuterGaps` is on for the same reason: a fullscreen window
    # otherwise fills the display right up to the bar (the bar stays reserved, so
    # it lands 24pt down with nothing between the two). With it, fullscreen takes
    # the same outer gaps as a tiled window and leaves the same strip.
    settings.gaps = {
      size = 8.0;
      fullscreenUsesOuterGaps = true;
      outer = {
        left = 8.0;
        right = 8.0;
        top = 10.0;
        bottom = 8.0;
      };
    };

    # The bar rides in the macOS menu-bar strip, split around the notch with the
    # active workspace docked on its left. The packaged default,
    # "moveBelowMenuBar", dodges the notch by dropping the island onto a second row
    # instead, which is what put two bars under the notch on the built-in display.
    # macOS's own bar is auto-hidden (`_HIHideMenuBar` in modules/darwin/default.nix),
    # so this is the only one up there.
    settings.workspaceBar = {
      notchMode = "splitActiveLeft";

      # The split islands sit `notchGap` (8pt, hard-coded in OmniWM) off their side
      # of the notch — but only when the active island is wider than the zone it is
      # allowed to be centred in. At the packaged 180pt the active island was
      # centred inside that zone and so ended ~21pt from the notch while the
      # passive island sat 8pt from it. 60 is the floor the app clamps this to,
      # which puts both sides on the same 8pt gap for any island wider than 60pt.
      notchActiveZoneWidth = 60.0;

      # `position` is `overlappingMenuBar`, so the bar floats over the top of the
      # display instead of taking a row of its own — inside the strip macOS keeps
      # for its (auto-hidden) menu bar, which is what leaves the tiled work area
      # starting at the bottom of that strip. The bar is 24pt in a 32pt strip and
      # bottom-aligned to it, so a window would otherwise start flush against the
      # bar; 1pt of offset lifts the bar off it and leaves one point of background
      # between the two.
      #
      # `reserveLayoutSpace` only matters in `belowMenuBar` mode, where the bar
      # takes a row that has to be carved out of the work area; kept on because the
      # settings below are written for this layout either way.
      #
      # A real macOS fullscreen Space is composited above everything, so a bar that
      # stays put is simply covered. Native fullscreen is the one case the layout
      # cannot help, so the bar steps aside instead.
      hideInNativeFullscreen = true;
      reserveLayoutSpace = true;
      yOffset = 1.0;
    };

    # OmniShell's Dynamic Island. The bar is full width, so the island is the
    # now-playing player: a compact black pill at the top centre — around the notch
    # on the built-in display — whenever a track is playing, expanding into the
    # artwork, scrubber and transport controls on hover or click. The master switch
    # lives here; the root widget, display scope and envelope are merged into the
    # active profile by `deployShell` (widgets.nix) from `island.toml`, and the
    # widget itself is `now-playing/init.luau`.
    settings.island.enabled = true;

    # OmniWM ships a 5pt focus ring, which reads heavy against 8pt gaps. Half of it
    # is still a clear outline, and it changes no layout: the ring is drawn in the
    # gap between windows, and each gap is already wider than either width.
    settings.borders.width = 2.5;

    # `singleWindowFit` is left at OmniWM's default, "fill": a lone window keeps its
    # 8pt side and bottom gaps anyway, because `fullscreenUsesOuterGaps` above lands
    # a fill window on the working frame those gaps were subtracted from. One window
    # on a workspace looks the same as several, in both layouts.
    #
    # Do not give it a value OmniWM does not define — the only ones it decodes are
    # "fill", "container_primary_span" (Niri only) and an explicit "WxH" size. A
    # commit here once set "preserve", which no OmniWM release defines, and a single
    # undecodable value makes OmniWM reject the *whole* settings file and run on its
    # packaged defaults: the bar dropped below the notch on a second row, the gaps
    # and hotkeys reverted, and `ipcEnabled` went back to false, which is what left
    # `omniwmctl` unable to reach the app. Nothing in the app says so; the rejection
    # is only in the unified log:
    #
    #   log show --predicate 'subsystem == "com.barut.OmniWM"' --last 10m

    # AeroSpace had no drop-down terminal, and OmniWM's binds Option+` by default.
    # Flip this to true to get its Ghostty-backed quake terminal.
    settings.quakeTerminal.enabled = false;

    # Ten workspaces, the TV's on the tertiary role — see `workspaceSpecs` in
    # apps.nix for why roles rather than display UUIDs, and why the role only holds
    # on the full three-display desk.
    settings.workspaces = omniwmLib.workspaces apps.workspaceSpecs;

    settings.appRules = lib.mapAttrsToList omniwmLib.appRule apps.appRules;

    # Only the bindings that differ from OmniWM's defaults. Resize is not listed
    # because OmniWM already matches AeroSpace there: Option+Plus/Minus resizes the
    # focused column and Option+Shift+Plus/Minus the window inside it, where
    # AeroSpace's `resize smart ±50` did both at once.
    settings.hotkeys = omniwmLib.hotkeys {
      # AeroSpace's focus keys, in place of OmniWM's Option+Arrow defaults.
      "focus.left" = "Option+H";
      "focus.down" = "Option+J";
      "focus.up" = "Option+K";
      "focus.right" = "Option+L";

      # …and its move keys, likewise in place of Option+Shift+Arrow.
      "move.left" = "Option+Shift+H";
      "move.down" = "Option+Shift+J";
      "move.up" = "Option+Shift+K";
      "move.right" = "Option+Shift+L";

      # OmniWM ships the workspace layout toggle on Option+Shift+L, the chord
      # move.right just took. When two actions claim one chord OmniWM drops *both*
      # from its registration, so neither fires; the toggle gives the key up, the
      # way focusPrevious gives up Option+Tab below.
      "toggleWorkspaceLayout" = "Unassigned";

      # AeroSpace's alt-tab switched to the previous workspace. OmniWM gives that
      # action Control+Option+Tab and binds Option+Tab to the previous *window*;
      # since one shortcut can only drive one action, focusPrevious gives up its
      # default to keep the AeroSpace behaviour on Option+Tab.
      "workspaceBackAndForth" = "Option+Tab";
      "focusPrevious" = "Unassigned";

      # AeroSpace's alt-0, paired with the tenth workspace declared in apps.nix.
      "switchWorkspace.9" = "Option+0";
      "moveToWorkspace.9" = "Option+Shift+0";

      # Step through the monitor's workspaces in order, where OmniWM leaves both
      # unassigned and AeroSpace had them on the same keys.
      #
      # Both are Option chords, so OmniWM pauses them while macOS Secure Input is
      # active — a password field, 1Password, Ghostty's Secure Keyboard Entry. It
      # pauses every shortcut that would type a character unless the chord uses
      # Control or Command, and these would type “ and ”. Bind Control+Left Bracket
      # / Control+Right Bracket instead if that bites.
      "switchWorkspace.previous" = "Option+Left Bracket";
      "switchWorkspace.next" = "Option+Right Bracket";

      # Closing a window, which OmniWM ships unassigned. It is an Option chord like
      # the two above, so the Secure Input caveat applies here too.
      "closeFocusedWindow" = "Option+q";

      # The command palette, which OmniWM ships on Control+Option+Space. Also an
      # Option chord that types a character — Option+S is ß — so it pauses under
      # Secure Input with the rest.
      #
      # It opens on whatever mode was last used, and Windows is only the default of
      # a fresh state: browsed apps once and Applications keeps coming back. 0.7.6
      # has no key that pins the opening mode. When a release carries the per-mode
      # actions, binding `openCommandPalette.windows` instead opens straight into
      # the window search every time.
      "openCommandPalette" = "Option+S";

      # OmniWM ships this one unassigned. It returns windows stranded on a display
      # that has gone away to the connected ones: the recovery key for anything the
      # `rescue-offscreen-windows` call in the reconcile could not reach, and for a
      # display that vanished without OmniWM noticing. `Control+Option+R` is
      # `resetWindowSecondarySpan`, so this takes the Shift chord; it is
      # Control-based, which keeps it firing while Secure Input has the Option
      # chords paused.
      "rescueOffscreenWindows" = "Control+Option+Shift+R";

      # Hides and restores the OmniShell bar without changing any setting, handing
      # the top strip back to macOS's (auto-hidden) menu bar and Control Center.
      # Unassigned upstream; Control-based, so Secure Input does not pause it.
      "toggleWorkspaceBarVisibility" = "Control+Option+B";
    };

    # Owned by the machine rather than this repo: every one of these is keyed by a
    # display UUID or records how the displays are arranged on the desk. The
    # activation script carries whatever the live file holds at these paths over to
    # the regenerated one, so they survive a switch. Set them up once with OmniWM's
    # own Monitors settings.
    preserveSettings = [
      "routing"
      "monitors"
      "monitorBarOverrides"
      "monitorDwindleOverrides"
      "monitorGapOverrides"
      "monitorNiriOverrides"
      "monitorOrientationOverrides"
    ];
  };
}
