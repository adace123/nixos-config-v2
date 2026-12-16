{ lib }:

# The apps this desk keeps on their own workspace, and the shapes OmniWM needs to
# say so. Plain data rather than a module: `settings.nix` turns it into OmniWM's
# `appRules` and `workspaces`, and `watchers.nix` reads the same entries back out
# for the reconcile script, so a bundle id or a workspace number is written once.
let
  # OmniWM's shipped minimum sizes for apps with known resize floors. Declaring
  # `appRules` replaces OmniWM's list wholesale instead of extending it, so they
  # are reproduced here; values are from the packaged version's
  # settings-defaults.toml.
  floor = minWidth: minHeight: { inherit minWidth minHeight; };

  # bundleId -> rule body. Floors are OmniWM's own; `assignToWorkspace` and
  # `layout = "float"` mirror the AeroSpace on-window-detected rules this file
  # replaces — browsers on 1, the TV on 2, terminals on 3, chat on 4, media on 5,
  # and the four windows that were floated rather than tiled.
  #
  # OmniWM's own floors, minus the entries for apps this machine does not have —
  # Commander One, Outlook, Firefox, Arc, iTerm2, kitty, Alacritty, VS Code and
  # Cursor. A rule for an absent app only fires if it is installed, so leaving
  # them was dead weight rather than a bug; they are gone so the list reads as
  # what this desk actually runs. Dia is the addition upstream does not carry.
  appRules = {
    "com.openai.codex" = floor 800.0 600.0;
    "com.apple.Safari" = floor 574.0 220.0;
    "app.zen-browser.zen" = floor 500.0 495.0;
    "com.apple.MobileSMS" = floor 660.0 320.0;

    # Browsers — workspace 1.
    "com.google.Chrome" = (floor 500.0 375.0) // {
      assignToWorkspace = "1";
    };
    # Dia keeps its floor and joins the group. The TV watcher sends its windows
    # to whatever workspace the TV is showing, so this is only its home when the
    # TV is away; `diaWorkspace` below reads it back out of here.
    "company.thebrowser.dia" = (floor 500.0 420.0) // {
      assignToWorkspace = "1";
    };

    # Terminals — workspace 3. (Workspace 2 is the TV's, see `workspaceSpecs`.)
    "com.mitchellh.ghostty" = (floor 90.0 48.0) // {
      assignToWorkspace = "3";
    };
    "com.apple.Terminal" = {
      assignToWorkspace = "3";
    };

    # Chat and calls — workspace 4.
    "com.hnc.Discord" = (floor 800.0 500.0) // {
      assignToWorkspace = "4";
    };
    "com.tinyspeck.slackmacgap" = {
      assignToWorkspace = "4";
    };
    "us.zoom.xos" = {
      assignToWorkspace = "4";
    };

    # Music — workspace 5.
    "com.spotify.client" = (floor 800.0 600.0) // {
      assignToWorkspace = "5";
    };

    # Floated rather than tiled: settings sheets, inspectors and pickers are not
    # useful as scrolling columns.
    "com.apple.systempreferences" = {
      layout = "float";
    };
    "com.apple.ActivityMonitor" = {
      layout = "float";
    };
    "com.apple.finder" = {
      layout = "float";
    };
    "com.1password.1password" = {
      layout = "float";
    };
  };

  # Workspace specs by position — `omniwmLib.workspaces` takes `name` from the
  # position, which is what the `assignToWorkspace` rules above address. The TV
  # takes the second slot so 📺 sits next to the browsers on the working desk.
  #
  # Ten workspaces named 1–10, assigned to the main display except 2, which is the
  # TV workspace and takes the tertiary role — the same shape OmniWM ships, plus
  # the tenth workspace AeroSpace's alt-0 bound. Roles are used rather than
  # display UUIDs so swapping monitors needs no change here.
  #
  # One TV workspace is enough: the watcher sends every Dia window to whatever
  # workspace the TV is showing, and back to the browsers' workspace when it goes.
  # `tertiary` is what lands it on the TV — the TV is deliberately left out of the
  # Monitor Roles ranking, so it sorts after the built-in display and the monitor
  # and takes the third role. With no TV connected that role has no display and
  # the workspace falls back to the monitor, which costs nothing for an empty
  # workspace but does mean ranking the TV would break this: a ranked TV becomes
  # secondary and the monitor becomes tertiary.
  #
  # The role only holds up on the full three-display desk. With the monitor away
  # the TV sorts second and takes `secondary`, `tertiary` is left without a
  # display, and this workspace falls back to the built-in — leaving the TV blank.
  # That is why the watcher does not simply trust the role: it moves the workspace
  # onto a TV that is showing nothing before reconciling.
  workspaceSpecs = [
    { }
    {
      displayName = "📺";
      monitorAssignment.type = "tertiary";
    }
  ]
  ++ lib.genList (_: { }) 8;

  # The apps the reconcile script moves. Dia is the one the TV argues with: while
  # the TV is connected as a display, every Dia window belongs on the workspace
  # that display is showing, and they go back to the browsers' workspace when it
  # does.
  #
  # OmniWM cannot express the TV half in `settings` — an app rule assigns a
  # *workspace*, and which display that workspace lands on is decided by its home
  # monitor, so a rule would pin Dia to one fixed TV workspace even with the TV
  # unplugged. `assignToWorkspace` also only applies while an app has no tracked
  # windows, so a second window opens on whatever workspace was active;
  # AeroSpace's on-window-detected rules applied to every window, and this is what
  # restores that.
  diaBundleId = "company.thebrowser.dia";
  ghosttyBundleId = "com.mitchellh.ghostty";

  # The workspace each app is assigned above, read back out of it so moving a rule
  # moves the reconcile with it.
  diaWorkspace = appRules.${diaBundleId}.assignToWorkspace;
  ghosttyWorkspace = appRules.${ghosttyBundleId}.assignToWorkspace;

  # The workspace the TV owns, read back out of `workspaceSpecs` by the role it is
  # assigned — so moving the 📺 entry is enough to move this with it. It is what
  # the reconcile moves onto a TV that is connected but showing nothing.
  tvWorkspace = toString (
    lib.lists.findFirstIndex (
      spec: (spec.monitorAssignment.type or null) == "tertiary"
    ) (throw "omniwm: no workspace in `workspaceSpecs` is assigned to the tertiary role") workspaceSpecs
    + 1
  );
in
{
  inherit
    appRules
    workspaceSpecs
    diaBundleId
    ghosttyBundleId
    diaWorkspace
    ghosttyWorkspace
    tvWorkspace
    ;

  # What the reconcile script reads out of this file, as shell variables it
  # sources (see `mkWatcher` in watchers.nix). Keeping them here is what stops a
  # bundle id or a workspace number being written twice.
  reconcileConfiguration = {
    OMNIWM_DIA_BUNDLE_ID = diaBundleId;
    OMNIWM_GHOSTTY_BUNDLE_ID = ghosttyBundleId;
    OMNIWM_DIA_WORKSPACE = diaWorkspace;
    OMNIWM_GHOSTTY_WORKSPACE = ghosttyWorkspace;
    OMNIWM_TV_WORKSPACE = tvWorkspace;
  };
}
