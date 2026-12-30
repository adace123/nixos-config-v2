# Changelog

All notable changes to this configuration are recorded here. Versions are
**CalVer** — `YYYY.MM.DD`, plus a `.N` suffix for a second release on the same
day — and each version is cut at one commit on `main`: the promotion commit that
turns `[Unreleased]` into a heading. The rules for adding an entry, and the
commit kinds that are exempt, live in
[AGENTS.md → Changelog & Versioning](AGENTS.md#changelog--versioning).

## [Unreleased]

### Added

- feat(pi): add the official Command Code provider package
- feat(t3code): manage T3 Code settings with programs.t3code and the t3-code cask
- feat(omniwm): show T3 Code threads in the OmniShell bar, fed by its state database
- feat(dathomir): run a T3 Code server as a remote environment for the desktop app
- feat(tailscale): grant endor tcp:3773 so it can reach dathomir's T3 Code server
- feat(dathomir): publish T3 Code at t3.figtreelab.dev through Caddy for phones and the web app
- feat(dathomir): install pi for T3 Code threads on the host, from the cached llm-agents build
- feat(dathomir): add nodejs so pi can install its own extensions, and the Command Code provider
- feat(dathomir): back T3 Code's user data up to R2 with an online SQLite snapshot
- feat(dathomir): keep T3 worktree cleanup on for the host's own environment
- feat(dathomir): give the T3 host a git identity and GH_TOKEN from sops, so agents can push
- feat(home-assistant): alert on weak Ring WiFi signal and Ring comm errors
- feat(infra): allow Tailscale SSH to cachyos as dale
- feat(omniwm): bind Control+Option+Shift+R to rescue offscreen windows
- feat(darwin): run Ollama as a per-user launchd agent, replacing LM Studio
- feat(claude): route subagent models by role (Explore on Haiku 5.5, review on Sonnet 5.5)
- feat(just): notify on sudo auth during switch whether or not the lid is closed
- feat(pi): run pi update --extensions at activation
- feat(home): add OmniWM as the tiling window manager, replacing AeroSpace
- feat(pre-commit): check that shebang scripts are executable
- feat(infra): refuse to destroy the converted dathomir instance by accident
- feat(dathomir): serve the beszel hub over the tailnet behind Caddy
- feat(infra): manage the ha and beszel DNS records in OpenTofu
- feat(dathomir): add Pocket ID for passkey logins to the beszel hub
- feat(darwin): resolve DNS through Cloudflare's resolvers
- feat(beszel): enable agents on dathomir and coruscant with a universal token
- feat(beszel): run hub and agents from upstream 0.21.0 release binaries for the service-logs panel
- feat(omniwm): send Dia to the TV and pin Dia and Ghostty to their workspaces
- feat(omniwm): bind the bracket keys to the previous and next workspace
- feat(omniwm): bind Option+Q to close the focused window
- feat(omniwm): bind Option+S to the command palette
- feat(home): add android-tools for adb access to the Fire TV
- feat(omniwm): focus the browsers' workspace when the lid closes
- feat(omniwm): replace the two TV workspaces with one 📺 workspace
- feat(nixos): deploy from CI over Tailscale with ntfy summaries and environment approval

- feat(just): build NixOS configurations on dathomir instead of the target host
- feat(beszel): collect SMART in the agent on hosts that run smartd
- feat(beszel): back the hub's PocketBase state up to R2
- feat(darwin): build before switching and hand failures to pi in the agent and just switch
- feat(omp): manage omp via nix with glm-5.3-flash default and muse-spark-1.3 advisor
- feat(omp): use muse-spark-1.3 for the slow tier instead of glm-5.3 (latency)
- feat(darwin): add Numbers and HP Print and Support to the Mac App Store apps
- feat(home-assistant): add a Ring dashboard for the alarm, doorbell and sensors
- feat(home-assistant): show the Aaron and Dale balcony door sensors on the Ring dashboard
- feat(home-assistant): bridge Ring doorbell via ring-mqtt with local RTSP for HA go2rtc
- feat(omp): auto-approve the edit, write and ast_edit tools
- feat(omp): add context7 and grep-mcp MCP servers
- feat(omp): share the grilling and grill-me skills with omp
- feat(omp): derive a catppuccin theme with a visible user-prompt bubble
- feat(omp): use glm-5.3-flash as the advisor model
- feat(omp): fail over across providers with retry.fallbackChains
- feat(omp): enable local memory and the learn tool via autolearn
- feat(omp): share the commit-all skill with omp
- feat(omp): use the nerd status line with mouse and subagent previews
- feat(omp): bind Alt+[ and Alt+] to the tree branch jumps
- feat(omp): add the nixos MCP server to the repo-local .omp/mcp.json
- feat(tailscale): lock down tailnet with tag-based grants, Terraform-managed policy
- feat(dathomir): rewrite coruscant reachability check to tailscale ping + Caddy 443
- feat(pre-commit): lint GitHub workflows with actionlint and zizmor
- fix(dathomir): bind Pocket ID and its actors port to 127.0.0.1
- feat(dathomir): monitor endpoints with Gatus behind Caddy at status.figtreelab.dev
- feat(dathomir): alert from Gatus to hosted ntfy.sh on endpoint failure
- feat(dathomir): ping Healthchecks.io as a dead-man's switch for the VPS itself
- feat(home-assistant): sign in with Pocket ID passkeys via hass-oidc-auth
- fix(home-assistant): pin hass-oidc-auth NAR hash, flat file hash can never verify
- fix(home-assistant): trigger front-door light on the local MQTT motion sensor instead of Ring cloud event
- fix(home-assistant): delete the official ring integration, doorbell fully on ring-mqtt
- feat(home-assistant): record 30s doorbell clips to /media with 7-day purge, no backup
- feat(home-assistant): bridge NextLock smart lock via hass-ttlock cloud integration
- feat(home-assistant): add ha-ttlock-ble for local Bluetooth lock control alongside the cloud integration
- feat(home-assistant): alert when the nightly backup has not succeeded in 26 hours
- feat(dathomir): deploy OpenKnowledge as wiki.figtreelab.dev, tailnet-only and backed up to R2
- chore(infra): add the wiki A record through OpenTofu
- feat(home): install agent-browser from llm-agents
- feat(omniwm): pin OmniWM 0.8.0 and show Herdr agent attention in the OmniShell bar
- feat(omniwm): give the OmniShell bar a dark Catppuccin theme with pill item backgrounds
- feat(omniwm): colour the OmniShell battery icon purple
- feat(omniwm): limit the bar to the first five workspaces and add a weather widget
- feat(omniwm): move the TV workspace to 2
- feat(omniwm): slim the bar, trim its centre title and mark occupied workspaces
- feat(omniwm): bind Control+Option+B to hide and restore the workspace bar
- feat(omniwm): add a Tailscale login-profile switcher to the bar
- feat(dathomir): serve Collie and the herdr core so the phone drives this host's agents
- feat(omniwm): show Bluetooth accessory batteries and charging state in the battery widget popout
- feat(omniwm): turn the now playing widget into a Dynamic Island that drops out of the bar
- feat(omniwm): show now playing as a regular bar widget on the notched display
- feat(home-assistant): open the WiZ UDP ports so bulbs are discovered and push state updates
- feat(dathomir): install git so agents can work on a checkout
- feat(omp): add GOAT-tuned model roles for task, plan, design, commit, tiny and vision
- feat(dathomir): offer a Tailscale exit node with cloud egress independent of the home uplink
- feat(dathomir): add Audiobookshelf (tailnet-only podcast/audiobook server)
- feat(dathomir): build audiobookshelf from the episode-covers fork
- feat(coruscant): advertise home LAN as Tailscale subnet route
- feat(darwin): replace Docker Desktop and colima with Kiri
- feat(omniwm): show Kiri's engine state and containers in the OmniShell bar
- feat(claude): keep worktrees under .claude/worktrees and sweep merged ones daily
- feat(omp): move the plan role to Amazon Ergo 1.0, now scored by Artificial Analysis
- feat(darwin): install Hex from the anomalyco tap with the brew cask

### Changed

- refactor(herdr): retire Herdr, its kanban/picker plugins, the OmniWM widget and the dathomir core
- feat(omp): disable the built-in browser and route web work to ego lite or agent-browser
- refactor(kanban): move the board into its own repo and consume it as a flake input
- refactor(dathomir): boot an Oracle platform image and convert to NixOS in place
- chore(secrets): drop dathomir's revoked ts-auth-key
- chore(pre-commit): stop yamlfmt reformatting sops ciphertext
- refactor(caddy): share the Cloudflare-plugin Caddy build via nix-caddy.nix
- refactor(beszel): move the hub off the Pi hosts, add agents on dathomir and coruscant
- refactor(beszel): authenticate agents with a universal token instead of per-system keys
- chore(infra): commit the provider lockfile for the Cloudflare provider
- refactor(omniwm): drop app rules for apps that are not installed
- refactor(omp): drop the oh-my-pi flake input, own the module and the theme
- chore(omp): move every model role and fallback chain to commandcode
- chore(llm-agents): keep upstream's nixpkgs pin so the agent binaries substitute
- refactor(omp): hand failed builds and activations to omp instead of pi
- chore(darwin): replace Handy with Hex for dictation
- chore(darwin): go back to the handy dictation cask
- chore(darwin): switch back to the Hex dictation cask
- feat(darwin): disable the Option+Command+Space Finder search window shortcut
- refactor(dathomir): replace Collie with the official Herdr mobile app over herdr-core
- refactor(zed): remove the Zed editor module, flake input, overlay and project config
- feat(omp): move the vision role to muse-spark-1.3
- chore(claude): drop the Read(*) allow, which auto mode makes redundant
- fix(omp): walk the fallback chain instead of retrying a rate-limited model
- feat(omp): add best-effort OpenCode Zen free fallbacks for commandcode
- chore(flake): bump omp to v19.4.1
- fix(omp): use display.toolActivity, which replaced hideToolActivity
- feat(omp): route slow, plan and commit to Muse Ember 1.1
- refactor(omniwm): split the module by concern, share the watcher plumbing and take OmniWM from the input
- feat(omniwm): restyle the OmniShell bar after the Gruvbox sketchybar setup
- chore(gitignore): ignore local agent, ruff cache and nginx log artifacts
- chore(flake): make nixvim, omp, hermes-agent and the darwin-x64 pins follow our nixpkgs
- refactor(nixos): share the restic to R2 job scaffolding in restic-backup.nix
- refactor(nixvim): express the keymaps as a table instead of 70 attribute sets
- refactor(nixos): move dathomir's inline host configuration into hosts/dathomir
- refactor: remove obsolete overrides, harden workflows/scripts, and deduplicate NixOS modules
- feat(omp): move security review to minimax-m4 and re-point the dead flint free fallback leg
- chore(flake): follow oh-my-pi main for omp instead of editing a release tag

### Fixed

- fix(just): resolve the pre-commit runner instead of trusting PATH
- fix(home): reload the sops-nix agent with kickstart instead of a bootout/bootstrap race
- fix(dathomir): create the audiobookshelf media directory under its own group
- fix(omniwm): show the charging bolt beside the battery percentage inside the cell
- fix(nixos): stabilise the Pi hosts with an LTS kernel, chrony, a watchdog and no esphome
- fix(omniwm): put the TV workspace on the TV when the monitor is away
- fix(claude): read auto-format hook input from stdin, register context7 at user scope, drop dead settings
- fix(claude): remove outputStyle, which matched no built-in style and had no effect
- fix(dathomir): use the platform image's real disk labels, including /boot
- fix(dathomir): add the NAT gateway the public-IP-less instance needs for egress
- fix(secrets): replace dathomir's revoked Tailscale auth key
- fix(dathomir): make the conversion script executable
- fix(ha): keep zigbee2mqtt's coordinator alive by opening the device cgroup
- fix(ha): order zigbee2mqtt after mosquitto so the coordinator survives a boot
- fix(ha): point zigbee2mqtt at 127.0.0.1, because localhost resolves to ::1 here
- fix(just): verify a deploy against the flake's build, not the host's own profile
- fix(ha): make the restic jobs wait for the repo lock instead of failing
- fix(home-assistant): merge the duplicated homeassistant block so the media allowlist survives
- fix(home-assistant): load UI scripts and scenes, and stop cancelling doorbell recordings
- fix(beszel): give the hub an APP_URL so alert links do not point at localhost
- fix(coruscant): advertise the home LAN as a /22, not a /24
- fix(pi): harden the USB root path and add a storage canary that reboots on write failure
- fix(pi): disable the reboot watchdog explicitly instead of inheriting systemd's 10 min default
- fix(pi): keep automatic updates, backups and GC off the boot clock step, and verify the store weekly
- feat(beszel): check coruscant's reachability from dathomir every 10 minutes
- fix(dathomir): read the Tailscale key file as root in the conversion guard
- fix(dathomir): mark the Tailscale state for preservation before nixos-infect runs
- fix(dathomir): set NODE on the already-NixOS convergence path
- fix(just): pass the deploy target to nixos-remote-build positionally
- fix(omniwm): stop move.right and the layout toggle sharing Option+Shift+L
- fix(darwin): install sofka as a homebrew-core formula, not a nonexistent cask
- fix(just): verify a deploy by the host's running generation, and accept a target
- fix(dathomir): cap boot generations so the 900MB /boot cannot fill
- fix(just): detach the sudo-auth notification so a switch cannot hang on it
- fix(pre-commit): use `excludes`, the option git-hooks.nix actually reads
- fix(dathomir-convert): refuse piped runs and say why a target is unreachable
- fix(beszel): keep the agents off until the hub can mint their keys
- fix(caddy): refresh the Cloudflare-plugin fixed-output hash
- fix(caddy): reload when the Caddyfile template changes, not just when a secret does
- fix(beszel): give agents the hub SSH public key (KEY), required alongside the universal token
- fix(beszel): give the agent journal access so service logs show in the hub UI
- fix(omniwm): split the workspace bar around the notch and auto-hide the macOS menu bar
- fix(darwin): pin cliamp's homebrew runtime libraries so cleanup stops zapping them
- fix(pre-commit): stop the gitleaks hook passing its own arguments twice
- fix(omniwm): rescue windows stranded on a display that disconnects
- fix(omniwm): keep the TV workspaces off the work monitor
- fix(omniwm): reserve layout space so windows clear the workspace bar
- fix(omniwm): widen the gap between the workspace bar and the window
- fix(omniwm): keep the gaps when a single window fills a workspace
- fix(omniwm): hide the workspace bar in native fullscreen
- fix(darwin): distrust the compromised eMudhra roots in the nix trust store
- fix(omniwm): drop the singleWindowFit value OmniWM cannot decode
- fix(omniwm): leave 1pt under the bar, even the notch gaps, halve the focus ring
- coruscant: cap journal, quiet Alexa logger, add SMART + voltage checks, trim recorder
- fix(pi): fail the under-voltage check so an alert can fire, not just a journal line
- fix(ci): require the flake checks and build the darwin configuration
- fix(omp): stop the setup wizard replaying after every switch and on every launch
- fix(omp): leave the wheel to the terminal so the transcript scrolls
- fix(omp): quiet the advisor to every 10th update, one note max, blockers only wake a finished turn
- fix(home-assistant): drop require_existing_user, absent in hass-oidc-auth v1.2.1
- docs(home-assistant,dathomir): note the OIDC client Access tab must allow users
- fix(darwin): drop the emSign G3 root from the cacert blacklist, which NSS 3.131.1 removed
- fix(just): refuse to switch without a terminal, and keep sudo failures away from pi
- docs(skills): harden commit-all sensitive-file sweep
- fix(home-assistant): drop the migrated http block from configuration.yaml
- fix(ha): cast refuel and trip-sampler template variables to float so the automations stop erroring on string arithmetic, and skip refuel detection while the odometer is unavailable
- fix(just): run omp interactively on switch failures so the repair streams live
- fix(just): detach terminal-notifier so a successful switch can't hang on its exit
- fix(just): report the OMP handoff mode and process exit on switch failures
- fix(pi): hold the Nix input at the last buildable revision until upstream repairs its install lock
- fix(omp): use the official v18.16.0 flake package and Home Manager module
- fix(darwin): stop remapping Caps Lock to Control so Handy can bind it as its dictation shortcut
- fix(nix): raise the zsh file-descriptor limit and prune Determinate's tarball cache so nix flake update stops failing with Too many open files
- fix(just): run the omp repair with the shell's own stdio as a normal saved session, so it stops hanging and leaving escape garbage
- fix(hermes): pin the flake input to the last revision packaged with npm, whose pnpm successor cannot build on darwin
- fix(caddy): refresh the vendor hash for 2.11.9 so fresh builds stop failing
- fix(ci): build dathomir's closure on the runner so a deploy cannot OOM the VPS
- fix(omniwm): force-replace the shell widget files so a leftover copy cannot block activation
- fix(darwin): unload launch agents loaded from outside `~/Library/LaunchAgents` before activation
- fix(nixos): cap local Nix builds to one job on the Pi hosts so a cold rebuild cannot OOM them
- fix(home-assistant): run the front-door motion light on the WiZ bulb for the whole night
- fix(omp): harden GOAT model routing fallback chains and isolate contributor endpoint
- fix(beszel): initialise the hub's restic repository on first backup
- fix(dathomir): link Collie's .env through a nixos-owned .config and run the prebuilt omp
- fix(infra): point tofu-env.sh at the admin age key so local plans decrypt secrets/oci.yaml
- fix(infra): pin dathomir's boot image and break-glass metadata so plans stop proposing a replacement
- fix(darwin): only auto-apply a lockfile-only diff, and never let the agent re-switch a repair
- fix(omp): make the headless repair read-only so a build log cannot rewrite the config
- fix(nixos): stop firewalling Home Assistant 8123 open on every interface
- fix(security): shut the installer, Caddy and container exposure paths
- fix(security): pin the agent and bootstrap supply chain
- fix(ci): require an approval gate on both deploy environments
- fix(secrets): ignore .env, which direnv exports into every process here
- fix(darwin): leave Hex hand-installed instead of declaring its cask, which refuses to adopt the existing /Applications/Hex.app and aborts activation
- fix(google-health): pin google-health-api 0.9.0 to match Home Assistant core
- fix(omp): replace removed OpenCode Zen free legs in the designer and vision fallback chains
- fix(caddy): refresh the 2.11.9 vendor hash so clean-checkout deploys build
- fix(audiobookshelf): pin the fork's server and client npm dependency hashes
- fix(omniwm): cap the bar's watcher logs and restart the job that owns each
- fix(omniwm): keep the OmniShell bar split around the notch at 28pt
- fix(omniwm): move the Kiri widget to the right end of the trailing lane so the notch cannot cover it
- fix(pi): send the Command Code session id via models.json compat
- fix(omp): force file-based Antigravity CLI credentials so antigravity-cli login works on macOS

### Security

- feat(ai): block secret reads and unpinned installers in Claude Code and Pi
- feat(home): hold package releases back a week across npm, pnpm, bun and uv
- feat(git): run gitleaks on every commit with a chained global hooksPath
- security: move SOPS secrets to post-quantum age recipients and run Tailscale 1.106.3 for ML-KEM WireGuard handshakes
- security: move Caddy to P-384/TLS 1.3, rotate the PQ key backup, and guard PQ SOPS keys
- fix(omniwm): refuse a non-loopback Host or Origin on the bar's loopback bridges

## [2026.10.07.3] - 2026-10-07

### Changed

- refactor(just): drop dead recipes and align update-input

## [2026.10.07.2] - 2026-10-07

### Fixed

- fix(commit-all): stop staging irrelevant files

## [2026.10.07.1] - 2026-10-07

### Added

- feat(just): add a release recipe

## [2026.10.07] - 2026-10-07

### Added

- docs(workflow): add CHANGELOG.md and require a per-commit entry
