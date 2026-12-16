{ inputs, ... }:
{
  imports = [
    inputs.git-hooks.flakeModule
  ];

  perSystem =
    {
      config,
      lib,
      pkgs,
      inputs',
      ...
    }:
    {
      # Formatter used by `nix fmt` (kept in sync with the pre-commit nixfmt hook)
      # nixfmt-tree discovers the git tree itself — bare nixfmt reads stdin and
      # breaks `nix fmt` (empty input parse error).
      formatter = pkgs.nixfmt-tree;

      # Pre-commit hooks configuration
      pre-commit.settings.hooks = {
        # Format Nix code
        nixfmt.enable = true;

        # Lint Nix code. This is git-hooks.nix's built-in hook, whose entry is
        # `statix check --format errfmt` with pass_filenames = false — statix
        # accepts a single target, so it checks the whole tree (honouring
        # .gitignore) instead of the staged files.
        #
        # Do NOT add `args = [ "fix" ]` to this hook. pre-commit appends args as
        # extra argv after the entry, so statix reads "fix" as its TARGET path,
        # prints `config error: path error: file not found: fix` and still exits
        # 0 — a silent no-op that checked nothing. There is no fix mode in the
        # built-in hook; run `statix fix` by hand to apply suggestions.
        #
        # `statix.toml` (repo root, picked up by statix's default `-c .`) turns
        # off `repeated_keys`; everything else statix reports must be fixed,
        # because `nix flake check` runs these hooks over the whole tree.
        statix.enable = true;

        # Find dead Nix code
        deadnix.enable = true;

        # Detect accidentally committed secrets and credentials
        #
        # Do NOT set `entry` here. git-hooks.nix's gitleaks hook already carries
        # `args = [ "git" "--pre-commit" "--redact" "--staged" "--verbose" ]`,
        # which pre-commit appends after the entry. Overriding the entry with a
        # full `gitleaks git --pre-commit --staged --redact` command made the
        # argv read `gitleaks git --pre-commit --staged --redact git ...`, and
        # gitleaks took the trailing `git` as the path to scan — every commit
        # died with `FTL stat git: no such file or directory`.
        gitleaks = {
          enable = true;
          name = "gitleaks";
          description = "Detect hardcoded secrets in staged changes";
          pass_filenames = false; # scans the staged diff itself
        };

        # Keep flake.nix nixConfig in sync with nix-caches.nix (the source of
        # truth). flake.nix must duplicate the lists because nix reads
        # nixConfig without evaluating imports.
        check-nix-caches-sync = {
          enable = true;
          name = "check-nix-caches-sync";
          description = "Verify flake.nix nixConfig matches nix-caches.nix";
          entry = "${pkgs.bash}/bin/bash ${../scripts/check-nix-caches-sync.sh}";
          files = "^(flake\.nix|nix-caches\.nix)$";
          pass_filenames = false;
        };

        # The herdr-kanban board's own checks (its `--selftest` and the
        # protocol-sync comparison) are `nix flake check` outputs in
        # adace123/herdr-kanban, gated by that repo's CI. They used to be hooks
        # here, with `files` patterns that could only ever match files in this
        # repo — so a plugin change made in the plugin repo was never checked by
        # them anyway.

        # Keep the justfile and its imported fragments formatted. `just --fmt`
        # only formats the file named by --justfile, so loop over all of them.
        justfmt = {
          enable = true;
          name = "justfmt";
          description = "Check justfile formatting";
          entry = "${pkgs.bash}/bin/bash -c 'for f in justfile just/*.just; do ${pkgs.just}/bin/just --fmt --check --justfile \"$f\" || exit 1; done'";
          files = "^(justfile|just/.*\\.just)$";
          pass_filenames = false;
        };

        # Check for merge conflicts
        check-merge-conflicts.enable = true;

        # Ensure files end with newline
        end-of-file-fixer.enable = true;

        # Check for case conflicts in filenames
        check-case-conflicts.enable = true;

        # A shebang script without the executable bit only fails when something
        # finally runs it — that is how `just dathomir-convert` died with exit 126
        # ("Permission denied") having done nothing at all. Its pair,
        # check-executables-have-shebangs, is deliberately not enabled: it flags
        # every executable file, and the repo has files whose exec bit is set by
        # whatever installs them rather than by git.
        check-shebang-scripts-are-executable.enable = true;

        # shellcheck for shell script analysis
        shellcheck = {
          enable = true;
          types = [ "shell" ]; # Check shell script files
        };

        # Shell script formatter
        shfmt = {
          enable = true;
          types = [ "shell" ]; # Format shell script files
        };

        # GitHub Actions: schema, expression contexts, runner labels and the
        # shell scripts inside `run:` blocks. The `shellcheck` hook above only
        # ever sees standalone `*.sh` files, so inline workflow shell was
        # otherwise unlinted.
        #
        # `entry` carries `-shellcheck=` because actionlint otherwise looks up
        # `shellcheck` on PATH, and inside the hook's sandbox that lookup can
        # fail silently — actionlint then skips the shell integration instead of
        # erroring, so `run:` scripts would quietly go unchecked.
        actionlint = {
          enable = true;
          entry = "${pkgs.actionlint}/bin/actionlint -shellcheck=${pkgs.shellcheck}/bin/shellcheck";
        };

        # GitHub Actions security audits: unpinned `uses:`, template injection
        # into `run:`, excessive/missing `permissions:`, credential persistence
        # from checkout, dangerous triggers.
        #
        # `--offline` keeps the hook hermetic. The advisory-DB audits
        # (`known-vulnerable-actions`, `impostor-commit`) need network, and
        # `nix flake check` runs this suite in a Nix build sandbox with none, so
        # without the flag they fail the check instead of being skipped. Run
        # `zizmor --persona=auditor .` by hand when you want them.
        zizmor = {
          enable = true;
          args = [ "--offline" ];
        };

        # MD
        markdownlint = {
          enable = true;
          entry = "${pkgs.markdownlint-cli2}/bin/markdownlint-cli2";
          types = [ "markdown" ];
          args = [
            "--fix"
            "--config"
            "./.markdownlint.json"
          ];
        };

        # Terraform lint
        tflint = {
          enable = true;
          types = [ "terraform" ]; # Lint Terraform files
        };

        # yaml - auto-formats yaml files
        yamlfmt = {
          enable = true;
          types = [ "yaml" ]; # Format YAML files
          settings.lint-only = false; # Actually format files, not just check
          # sops files are machine-written and their ciphertext gains nothing from
          # reformatting: yamlfmt re-indents it, which fails the commit once
          # ("files were modified by this hook") and leaves a noisy diff.
          # NB: the option is `excludes` (a list) — git-hooks.nix silently accepts
          # and ignores a singular `exclude`.
          excludes = [ "^secrets/" ];
        };
      };

      # Use alternative pre-commit implementation
      pre-commit.settings.package = pkgs.prek;

      # Add pre-commit hooks to devShell
      devShells.default = pkgs.mkShell {
        inputsFrom = [
          config.pre-commit.devShell
        ];

        packages =
          with pkgs;
          [
            # Nix tools
            nil
            nixd

            # Development utilities
            git
            just

            # Documentation
            mdbook

            # Secrets management (sops-nix)
            age
            sops
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            inputs'.darwin.packages.darwin-rebuild
          ];

        shellHook = ''
          echo "🚀 Welcome to nixos-config-v2 development shell"
          echo ""
          echo "✓ Pre-commit hooks installed!"
          echo "  Run 'pre-commit run --all-files' to check all files"
          echo ""
          echo "Available commands:"
          echo "  just                - List all just commands"
          echo "  just check          - Run all checks"
          echo "  just switch         - Apply configuration"
          echo ""
        '';
      };
    };
}
