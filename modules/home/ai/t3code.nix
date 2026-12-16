_:
# T3 Code — the desktop app that hosts agent threads. The app itself comes from
# the `t3-code` Homebrew cask (modules/darwin/homebrew.nix), not from Nix: it is
# a self-updating beta, so a store copy would either go stale or be ignored by
# the app's own updater. `package = null` is what keeps this module off
# `home.packages`; it owns settings only.
#
# `mutableUserSettings` keeps its default (true), so activation merges the keys
# below over the live ~/.t3/userdata/settings.json (`jq '$dynamic * $static'`)
# rather than replacing the file. Anything not named here stays exactly as the
# app wrote it. That is deliberate for the two settings that must not live in a
# public repo:
#
#   projectSettingsOverrides                          per-project state
#   providerInstances.opencode.config.serverPassword  a provider credential
#
# client-settings.json (window, voice and browser state) and keybindings.json
# are left app-owned too: neither option is set below, so neither file is
# touched.
{
  programs.t3code = {
    enable = true;
    package = null;

    userSettings = {
      favorites = [
        {
          provider = "claudeAgent";
          model = "claude-opus-5-5";
        }
        {
          provider = "pi";
          model = "command-code/deepseek/deepseek-v4.1-flash";
        }
      ];

      # T3 worktrees live under ~/.t3/worktrees, outside the roots that
      # git-worktree-gc sweeps (see worktree-gc.nix), so T3 cleans up its own:
      # on merge of the pull request, and on deletion of the thread.
      storageCleanup = {
        worktreeOnMerge = true;
        worktreeOnDelete = true;
      };

      providerInstances = {
        claudeAgent = {
          driver = "claudeAgent";
          usageAccess = "allowed";
        };
        codex = {
          driver = "codex";
          enabled = false;
        };
        opencode = {
          driver = "opencode";
          displayName = "OpenCode";
          enabled = false;
          # Only the endpoint: serverPassword stays app-owned.
          config.serverUrl = "https://opencode.ai/zen/go/v1";
        };
        pi = {
          driver = "pi";
          displayName = "Pi";
          enabled = true;
          usageAccess = "allowed";
        };
      };

      projectSettingsFolded = true;
      providerDisplayNamesMigrated = true;
      githubStarPromptDismissed = true;
      idleCompaction = "onReturn";
      sidebarAutoSettleOnMerge = false;
    };
  };
}
