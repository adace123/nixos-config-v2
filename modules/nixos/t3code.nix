{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  llmAgents = inputs.llm-agents.packages.${system};

  # Trimmed to the providers used from this host. The default set is codex,
  # claude-code, cursor-agent, grok and opencode, which would put five agent CLIs
  # on a 45 GB Always-Free disk for the ones threads here actually use.
  # llm-agents is used rather than pkgs.t3code for the same reason claude.nix
  # uses it: cache-backed prebuilt binaries, so a rebuild is a substitution.
  #
  # pi is llm-agents' pi (github:earendil-works/pi, the same upstream the Mac's
  # `inputs.pi` pins) rather than that input itself: the pinned 1.4.0 has no
  # aarch64-linux build in any configured substituter, so using it would compile
  # on this 2 vCPU box, while 1.10.0 substitutes from cache.numtide.com. The two
  # are independent agents, so the versions do not have to match — move this to
  # `inputs.pi` only if same-version everywhere is worth the build.
  t3code = llmAgents.t3code.override {
    providerPackages = [
      llmAgents.claude-code
      llmAgents.codex
      llmAgents.pi
    ];
  };
in
# T3 Code as a *remote environment*: the desktop app on endor links to this
# host over the tailnet and runs agents here, with the work staying here.
#
# Declarative on purpose. Upstream's own install is `t3 service install`, a
# systemd *user* unit that `t3 update` rewrites — which would fight the flake
# for ownership of the version, and needs lingering to survive logout. This is a
# system unit instead: the version is whatever the lock pins, and there is no
# user manager to keep alive.
#
# The Mac side is `t3 environment link` (Settings → Sharing & access), and the
# host side is a pairing code from `t3 pair` — codes are never written to logs,
# and a new client needs one even though the port is reachable on the tailnet.
{
  # `pi` is on the system PATH too, not only on the server's: the provider's
  # credentials live in the user's own ~/.pi, so it has to be runnable as `nixos`
  # over SSH to sign in once before any thread here can use it.
  #
  # nodejs is for pi's own package manager: `pi install`/`pi update` shell out to
  # npm to fetch extensions (the Command Code provider is an npm package), and the
  # host has no node otherwise. Running pi does not need it — only installing does.
  environment.systemPackages = [
    t3code
    llmAgents.pi
    pkgs.nodejs
    # The agents get these from the unit's own `path`, but the login shell needs
    # them too: `gh auth login` is how this host obtains the credentials the
    # agents then use, and it is the only way to work here by hand.
    pkgs.git
    pkgs.gh
  ];

  # Commits made on this host have to be attributed the same way the Mac's are
  # (modules/home/git.nix) — without an identity git refuses to commit at all, so
  # an agent would fail at its first `git commit`. The identity is not a secret;
  # the credential is, and comes from `gh auth login` below.
  #
  # gh doubles as git's credential helper, which is what makes `git push` over
  # HTTPS work once gh is signed in (`gh auth setup-git` would write the same
  # thing per user; this puts it in /etc/gitconfig so it applies to the service's
  # agents too). No signing key: 1Password's SSH agent is not on this host, and a
  # signingkey without a reachable agent would make every commit fail.
  programs.git = {
    enable = true;
    config = {
      user = {
        name = "aaron.feigenbaum";
        email = "noreply@github.com";
      };
      init.defaultBranch = "main";
      pull.rebase = false;
      fetch.prune = true;
      credential."https://github.com".helper = "!${pkgs.gh}/bin/gh auth git-credential";
    };
  };

  # Worktree cleanup is a setting of *this environment*, not of the app: threads
  # here branch into worktrees under ~/.t3/worktrees, and T3 only removes one
  # when told to. The desktop's copy is Nix-managed (modules/home/ai/t3code.nix);
  # this host's settings.json belongs to the server — it writes provider
  # instances, favourites and project overrides there — so these two keys are
  # merged in on every activation rather than owning the file. Turn them off in
  # the GUI and the next switch sets them again: the declaration wins.
  system.activationScripts.t3codeWorktreeCleanup = ''
    install -d -o nixos -g users -m 700 /home/nixos/.t3/userdata
    ${pkgs.nodejs}/bin/node -e '
      const fs = require("fs");
      const file = "/home/nixos/.t3/userdata/settings.json";
      let settings = {};
      try {
        settings = JSON.parse(fs.readFileSync(file, "utf8"));
      } catch (error) {
        if (error.code !== "ENOENT") throw error;
      }
      settings.storageCleanup = {
        ...(settings.storageCleanup || {}),
        worktreeOnMerge: true,
        worktreeOnDelete: true
      };
      fs.writeFileSync(file, JSON.stringify(settings, null, 2));
    '
    chown nixos:users /home/nixos/.t3/userdata/settings.json
    chmod 600 /home/nixos/.t3/userdata/settings.json
  '';

  # gh has no browser here to finish `gh auth login`, so its token lives in sops
  # and reaches the server as an environment variable — gh reads GH_TOKEN before
  # its own config, so both `gh pr create` and `git push` (through the credential
  # helper above) work with no interactive step and nothing in the Nix store.
  #
  # The rendered file is also readable by `nixos`, so an SSH session gets the same
  # thing with `set -a; . /run/secrets-rendered/t3code-env; set +a`.
  # Rotating the token triggers a restart via sops-nix's `restartUnits` so the
  # service picks up the new rendered EnvironmentFile automatically.
  sops.secrets.gh-token = {
    restartUnits = [ "t3code.service" ];
  };

  sops.templates."t3code-env" = {
    content = ''
      GH_TOKEN=${config.sops.placeholder.gh-token}
    '';
    owner = "nixos";
    group = "users";
    mode = "0400";
  };

  systemd.services.t3code = {
    description = "T3 Code server (remote environment for the desktop app)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];

    # Agents work on checkouts in this user's home, so the server runs as them
    # and inherits the credentials their own logins created. Never root.
    #
    # T3CODE_LAN binds the LAN and tailnet addresses instead of loopback; this
    # host has no public IP and no vhost in front of it, and the tailnet is the
    # only way in. Binding is not the access control — pairing is.
    #
    # `--tailscale-serve` would put real HTTPS in front of it
    # (https://dathomir-1.<tailnet>.ts.net) but needs the tailscale CLI and
    # operator rights inside the unit; plain HTTP over WireGuard is enough for a
    # linked environment.
    environment = {
      HOME = "/home/nixos";
      T3CODE_HOME = "/home/nixos/.t3";
      T3CODE_LAN = "true";
      DO_NOT_TRACK = "1";
    };

    # `git` and `gh` are what an agent needs to commit, push, and open the pull
    # request a linked thread is about; the t3code wrapper adds the providers.
    path = [
      pkgs.git
      pkgs.gh
      pkgs.coreutils
    ];

    serviceConfig = {
      User = "nixos";
      Group = "users";
      WorkingDirectory = "/home/nixos";
      ExecStart = "${lib.getExe' t3code "t3"} serve --mode web --no-browser";
      Restart = "always";
      RestartSec = 5;

      # The server is small; the agents it spawns are not, and they are what
      # fills a 2 vCPU / 12 GB box. Keep it restarting when an agent is OOM
      # killed rather than tearing down every thread with it.
      OOMPolicy = "continue";

      # GH_TOKEN for gh and the git credential helper (see sops.templates above).
      EnvironmentFile = config.sops.templates."t3code-env".path;
    };

    # A new template text (not a new value) forces a restart; see the note above.
    restartTriggers = [
      (pkgs.writeText "t3code-env-source" config.sops.templates."t3code-env".content)
    ];
  };
}
