{ pkgs, ... }:
{
  home = {
    packages = with pkgs; [
      nodejs # Provides node and npm
      # Bun - Fast all-in-one JavaScript runtime (default)
      bun # JavaScript runtime, bundler, test runner, package manager

      # Node.js for compatibility (available via node22/node20 commands)
      # nodejs_22 is available via alias 'node22' command
      # nodejs_22 is available via alias 'node20' command

      # Development tools
      typescript
      typescript-language-server
      vscode-langservers-extracted # HTML, CSS, JSON, ESLint LSP
      prettier
      eslint
      npm-check-updates # Update package.json dependencies

      # Build and dev tools
      nodemon

      # Utilities
      serve # Static file server
      http-server # Simple HTTP server
    ];

    # Bun and JavaScript environment configuration
    sessionVariables = {
      # Bun configuration (default runtime)
      BUN_INSTALL = "$HOME/.bun";

      # Node configuration (for compatibility)
      NODE_OPTIONS = "--max-old-space-size=4096"; # Increase memory limit

      # npm configuration
      NPM_CONFIG_FUND = "false"; # Disable npm funding messages
      NPM_CONFIG_AUDIT = "false"; # Disable automatic audit on install
      NPM_CONFIG_UPDATE_NOTIFIER = "false"; # Disable update notifications

      # pnpm configuration
      PNPM_HOME = "$HOME/.local/share/pnpm";
    };

    # Update PATH for package managers (Bun first for priority)
    sessionPath = [
      "$HOME/.bun/bin"
      "$HOME/.local/share/pnpm"
    ];

    file = {
      # Bun configuration (replaces .npmrc as default)
      ".bunfig.toml".text = ''
        # Install behavior
        [install]
        exact = true
        production = false
        optional = true
        dev = true
        peer = true
        frozen = false

        # Supply chain: bun counts seconds, so 604800 = 7 days. The same
        # hold-back as npm's `min-release-age` and pnpm's `minimumReleaseAge`
        # — see `.npmrc` above for why. Bun only runs lifecycle scripts for
        # packages listed in `trustedDependencies`, so the script gate is its
        # default rather than something to switch on.
        minimumReleaseAge = 604800

        # Performance
        cache = "~/.bun/install/cache"

        # Registry
        registry = "https://registry.npmjs.org"

        # Lockfile
        lockfile = true
      '';

      # npm configuration (for when using Node directly)
      #
      # Deliberately no `prefer-offline=true`: npm maps it to HTTP cache mode
      # `force-cache`, which serves cached registry metadata of any age. The
      # registry serves the compressed and full packuments for a package
      # separately (`vary: accept`), so a stale full copy can advertise a
      # `latest` dist-tag it does not contain — npm then dies with `ETARGET No
      # matching version found for <pkg>@<version>`, and `npm view` reports old
      # versions. Default revalidation is cheap: metadata is `max-age=300` and
      # tarballs stay cached.
      ".npmrc".text = ''
        # Performance
        progress=false

        # Security
        audit=false
        fund=false

        # Package installation
        save-exact=true
        engine-strict=true

        # Supply chain. Most malicious releases are yanked within days, so
        # refuse anything published in the last week and stay a week behind
        # rather than installing whatever a compromised maintainer account
        # pushed an hour ago. `min-release-age` is npm 11.6+.
        min-release-age=7

        # No lifecycle script runs for a package this file has not approved.
        # A postinstall is arbitrary code with the installing user's rights — the
        # most common way a supply-chain compromise actually executes — and
        # native packages that need one are the exception, not the rule.
        #
        # Approving is declarative on purpose. `~/.npmrc` is a read-only
        # home-manager symlink, so `npm install-scripts approve` cannot write
        # here; add the package below instead, where the change is reviewable
        # and lands on every machine:
        #
        #   allow-scripts[]=esbuild
        #
        # `strict-allow-scripts` turns the gate into an error the install can no
        # longer ignore (ESTRICTALLOWSCRIPTS). Without it npm only warns and
        # installs anyway, which is what it did for years.
        strict-allow-scripts=true

        # Display
        unicode=true
      '';

      # pnpm configuration
      ".config/pnpm/rc".text = ''
        # Store configuration
        store-dir=~/.local/share/pnpm/store

        # Performance
        prefer-offline=true

        # Supply chain: pnpm counts minutes, so 10080 = 7 days. The same
        # hold-back as npm's `min-release-age` (see `.npmrc` above for why).
        # pnpm 10.16+. A build-script approval is `onlyBuiltDependencies` in
        # the project's package.json, or `only-built-dependencies[]=<pkg>` here.
        minimumReleaseAge=10080

        # Lockfile
        lockfile=true

        # Display
        reporter=default
      '';
    };
  };

  # Shell aliases for JavaScript development
  programs.zsh.shellAliases = {
    # Node version management (use bun as default, node via explicit versions)
    # NOTE: `node`/`npm` are intentionally NOT aliased to bun — many tools shell
    # out to the real binaries and break under bun.
    node22 = "${pkgs.nodejs_22}/bin/node";
    npm22 = "${pkgs.nodejs_22}/bin/npm";

    # npm shortcuts (using bun)
    ni = "bun install";
    nis = "bun add";
    nid = "bun add --dev";
    nig = "bun add --global";
    nr = "bun run";
    nrs = "bun run start";
    nrb = "bun run build";
    nrt = "bun test";
    nrd = "bun run dev";
    nu = "bun update";
    ncu = "npm-check-updates";

    # pnpm shortcuts
    pn = "pnpm";
    pni = "pnpm install";
    pna = "pnpm add";
    pnad = "pnpm add -D";
    pnr = "pnpm run";
    pnrs = "pnpm run start";
    pnrb = "pnpm run build";
    pnrt = "pnpm run test";
    pnrd = "pnpm run dev";

    # yarn shortcuts
    yi = "yarn install";
    ya = "yarn add";
    yad = "yarn add --dev";
    yr = "yarn run";
    yrs = "yarn run start";
    yrb = "yarn run build";
    yrt = "yarn run test";
    yrd = "yarn run dev";

    # Bun shortcuts
    b = "bun";
    bi = "bun install";
    ba = "bun add";
    bad = "bun add --dev";
    br = "bun run";
    brs = "bun run start";
    brb = "bun run build";
    brt = "bun test";
    brd = "bun run dev";
    bx = "bunx"; # Like npx
  };
}
