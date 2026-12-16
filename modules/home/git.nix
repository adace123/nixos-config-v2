{ pkgs, ... }:
let
  # Git hook names that run on the client. Each one gets a dispatcher below, so
  # setting `core.hooksPath` globally does not silently disable a hook a repo
  # installed for itself — which is the trap with a bare global hooks path, and
  # would have turned off `pre-commit`'s hooks in every repo that uses it.
  clientHooks = [
    "applypatch-msg"
    "commit-msg"
    "post-applypatch"
    "post-checkout"
    "post-commit"
    "post-index-change"
    "post-merge"
    "post-rewrite"
    "pre-applypatch"
    "pre-auto-gc"
    "pre-commit"
    "pre-merge-commit"
    "pre-push"
    "pre-rebase"
    "prepare-commit-msg"
  ];

  # One dispatcher per hook name. It scans with gitleaks (pre-commit only, since
  # that is the hook that sees staged content) and then hands off to whatever
  # hook the repository installed for itself.
  #
  # `git rev-parse --git-path hooks/<name>` is NOT usable here: with
  # `core.hooksPath` set, it resolves through that setting and returns this very
  # directory, so the chain would recurse instead of reaching the repo's hook.
  # `--git-common-dir` ignores `core.hooksPath`, and is absolute in a linked
  # worktree while an ordinary checkout gets a plain relative `.git`.
  dispatcher =
    hook:
    pkgs.writeTextFile {
      name = "git-hook-${hook}";
      executable = true;
      text = ''
        #!${pkgs.runtimeShell}
        set -eu

        hook=$(basename "$0")

        if [ "$hook" = pre-commit ]; then
          # Staged content only, and redacted: the point is to stop the commit, not
          # to print the secret into the terminal or a CI log. A non-zero exit
          # aborts the commit; `git commit --no-verify` is the deliberate override.
          #
          # `--log-level warn` rather than the default: gitleaks logs a progress
          # line per commit at info level, which is three lines of noise on every
          # commit in every repository. `--verbose` still prints a real finding in
          # full, so a hit names the file, rule and line.
          ${pkgs.gitleaks}/bin/gitleaks git --pre-commit --staged --redact --no-banner --log-level warn --verbose
        fi

        common=$(git rev-parse --git-common-dir)
        case "$common" in
          /*) ;;
          *) common=$(git rev-parse --show-toplevel)/$common ;;
        esac

        target=$common/hooks/$hook
        if [ -x "$target" ] && [ "$target" != "$0" ]; then
          exec "$target" "$@"
        fi

        exit 0
      '';
    };

  hooksDir = pkgs.linkFarm "git-hooks" (
    map (hook: {
      name = hook;
      path = dispatcher hook;
    }) clientHooks
  );
in
{
  # Git configuration
  programs.git = {
    enable = true;

    settings = {
      user = {
        name = "aaron.feigenbaum";
        email = "noreply@github.com";
        # Signing key from 1Password
        signingkey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH6NoE7HzOLf05FzjkbsQQkMSbe6AJEm2fgNZeaO6RAe";
      };

      init = {
        defaultBranch = "main";
      };

      pull = {
        rebase = false;
      };

      # Drop remote-tracking refs of deleted (merged) branches on every fetch,
      # so `[gone]` upstreams show up for git-worktree-gc without it fetching.
      fetch = {
        prune = true;
      };

      core = {
        excludesfile = "~/.config/git/ignore";
        # A gitleaks scan in front of every commit, in every repository — not
        # only the ones that opted into pre-commit. The dispatcher chains to the
        # repo's own hook, so pre-commit, prek and any other hooks installed in
        # the repo keep working; see the `clientHooks` note above for why that
        # chaining is there at all.
        hooksPath = "${hooksDir}";
      };

      commit = {
        gpgsign = true;
      };

      gpg = {
        format = "ssh";
      };

      "gpg \"ssh\"" = {
        # Use 1Password for SSH signing
        program = "/Applications/1Password.app/Contents/MacOS/op-ssh-sign";
      };
      credential."https://github.com" = {
        helper = "!${pkgs.gh}/bin/gh auth git-credential";
      };
      credential."https://gist.github.com" = {
        helper = "!${pkgs.gh}/bin/gh auth git-credential";
      };
    };

    # Conditional includes for work projects
    includes = [
      {
        condition = "gitdir:~/Projects/work/";
        path = "~/.config/git/work-config"; # Private file on my laptop
      }
    ];
  };

  # SSH configuration
  programs.ssh = {
    enable = true;

    # Disable default config and set explicitly
    enableDefaultConfig = false;

    settings = {
      # Required for extraConfig to work
      "*" = { };
    };

    # Use extraConfig to properly quote paths with spaces
    extraConfig = ''
      Host *
        IdentityAgent "~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
        ServerAliveInterval 60
        ServerAliveCountMax 3

      Match host github.com
        HostName github.com
        User git
        # identityFile managed by 1Password SSH agent

      Include ~/.ssh/work-config
    '';
  };

  home.file = {
    # Global gitignore
    ".config/git/ignore".text = ''
      # Python
      __pycache__/
      *.py[cod]
      *$py.class
      *.so
      .Python
      build/
      develop-eggs/
      dist/
      downloads/
      eggs/
      .eggs/
      lib/
      lib64/
      parts/
      sdist/
      var/
      wheels/
      *.egg-info/
      .installed.cfg
      *.egg
      MANIFEST
      .venv/
      env/
      venv/
      ENV/
      .uv/
      .coverage
      .pytest_cache/
      .mypy_cache/
      .ipynb_checkpoints

      # Node.js
      node_modules/
      npm-debug.log*
      yarn-debug.log*
      yarn-error.log*
      package-lock.json
      yarn.lock
      pnpm-lock.yaml
      bun.lockb
      .bun/
      dist/
      build/
      out/
      .next/
      .nuxt/
      .cache/
      *.tsbuildinfo
      coverage/

      # Environment files
      .env
      .env*.local

      # OS files
      .DS_Store
      Thumbs.db

      # Editor directories
      .vscode/
      .idea/
      *.swp
      *.swo
      *~

      # AI agent artifacts (transient, repo-local, never committed)
      .pi/plans/
      .pi/tasks/
      .claude/worktrees/

      # Logs
      logs/
      *.log
    '';

    # Create example work config files (these won't be managed, just examples)
    ".ssh/work-config.example".text = ''
      # Example work SSH configuration
      # Copy this to ~/.ssh/work-config and update with your actual work git server

      # Example for work GitLab/GitHub Enterprise/Bitbucket
      # When using 1Password SSH agent, identity is managed automatically
      Host work-git gitlab-work github-enterprise
        HostName git.yourcompany.com
        User git

      # You can add multiple work git servers here
      # Host another-work-git
      #   HostName git.another.com
      #   User git
    '';

    ".config/git/work-config.example".text = ''
      # Example work git configuration
      # Copy this to ~/.config/git/work-config and customize

      [user]
        name = Aaron Feigenbaum
        email = your.work.email@company.com
        # Replace with your work public key from 1Password
        signingkey = ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIWorkKeyHere

      [core]
        # Any other work-specific git settings

      [url "git@work-git:"]
        # Automatically use work-git host for company repos
        insteadOf = https://git.yourcompany.com/
    '';
  };
}
