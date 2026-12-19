{ inputs, ... }:
let
  hosts = import ../hosts;
  coruscantHost = hosts.coruscant;
  dathomirHost = hosts.dathomir;
  threepioHost = hosts.threepio;
  inherit (inputs) nixos-raspberrypi;

  mkPiSystem =
    host: modules:
    inputs.nixpkgs.lib.nixosSystem {
      inherit (host) system;
      specialArgs = {
        inherit
          inputs
          host
          nixos-raspberrypi
          ;
      };
      inherit modules;
    };

  mkSystem =
    host:
    {
      modules,
      extraSpecialArgs ? { },
    }:
    inputs.nixpkgs.lib.nixosSystem {
      inherit (host) system;
      specialArgs = {
        inherit inputs host;
      }
      // extraSpecialArgs;
      inherit modules;
    };

  # Modules shared by every Raspberry Pi / Turing Pi node configuration.
  #
  # The build cap is not cosmetic: `common.nix` sets `max-jobs = 4` and
  # `cores = 4` for every NixOS host, which on a 4 GB Pi 4 is 16 compiler
  # processes against 3.7 GB of RAM plus 1.8 GB of zram — that is what
  # OOM-killed coruscant during a cold rebuild on 2026-10-23. Deploys build on
  # dathomir by default (`BUILD_HOST` in the justfile), so this only governs the
  # `BUILD_HOST=local` fallback and the first rebuild after a fresh flash; one
  # job keeps those survivable instead of a hard stop.
  piLocalBuildModule = {
    nix.settings = {
      max-jobs = inputs.nixpkgs.lib.mkForce 1;
      cores = inputs.nixpkgs.lib.mkForce 2;
    };
  };
  piBaseModules = [
    nixos-raspberrypi.lib.inject-overlays
    nixos-raspberrypi.nixosModules.raspberry-pi-4.base
    nixos-raspberrypi.nixosModules.trusted-nix-caches
    inputs.sops-nix.nixosModules.sops
    piLocalBuildModule
  ];
  sdImageModule = nixos-raspberrypi.nixosModules.sd-image;

  # Build both the running-system config and its bootable sd-image variant for
  # a Pi host. systemModule is the storage module for the running system
  # (e.g. ssd.nix or sd.nix); imageModule is what the sd-image bakes — the
  # installer module, or the storage module itself for SD-booted nodes.
  mkPiHost =
    host:
    {
      systemModule,
      imageModule,
    }:
    {
      "${host.hostName}" = mkPiSystem host (piBaseModules ++ [ systemModule ]);
      "${host.hostName}-sd-image" = mkPiSystem host (
        piBaseModules
        ++ [
          sdImageModule
          imageModule
        ]
      );
    };
in
{
  flake.nixosConfigurations =
    mkPiHost coruscantHost {
      systemModule = ../modules/nixos/ssd.nix;
      imageModule = ../modules/nixos/installer.nix;
    }
    // mkPiHost threepioHost {
      systemModule = ../modules/nixos/sd.nix;
      imageModule = ../modules/nixos/sd.nix;
    }
    // {
      # dathomir boots an Oracle *platform* image (Ubuntu) on an Always Free
      # tenancy and is converted to NixOS in place by scripts/dathomir-convert.sh —
      # an Always Free tenancy has custom-image-count = 0, so the former
      # "build a qcow2, import it as a custom image" path could never work. Hence
      # no virtualisation/oci-image.nix here and no OCIImage output to build.
      # See docs/dathomir.md.
      "${dathomirHost.hostName}" = mkSystem dathomirHost {
        modules = [
          inputs.sops-nix.nixosModules.sops
          ../hosts/dathomir/configuration.nix
        ]
        # The agent is gated on the same per-host flag the Pi hosts use, because its
        # key is minted by the hub and a declared-but-missing secret fails
        # activation — so the hub has to be deployed, and a system added to it,
        # before the agent can be switched on here.
        ++ inputs.nixpkgs.lib.optional (dathomirHost.beszelAgent or false) ../modules/nixos/beszel-agent.nix
        # The hub's own state — users, alert rules, and the keypair every agent
        # verifies — exists only in its PocketBase data dir, so it gets a restic job
        # of its own. Unconditional: the hub always runs on this host.
        ++ [ ../modules/nixos/beszel-hub-restic.nix ]
        # Gatus endpoint monitoring and its history backup. Unconditional like the
        # hub: Gatus always runs on this host.
        ++ [
          ../modules/nixos/gatus.nix
          ../modules/nixos/gatus-restic.nix
        ]
        # The wiki and its backup. Like the hub and Gatus, unconditional: the
        # service is the point of the host's presence on the tailnet, and its
        # state dir is the only copy of the notes clone on this machine.
        ++ [
          ../modules/nixos/open-knowledge.nix
          ../modules/nixos/open-knowledge-restic.nix
        ]
        # Audiobookshelf and its backup. Unconditional like the wiki: the
        # service is the point, and its state dir (users, libraries, progress
        # and the podcast MP3s under it) is the only copy on this machine.
        ++ [
          ../modules/nixos/audiobookshelf.nix
          ../modules/nixos/audiobookshelf-restic.nix
        ]
        # Dead-man's switch: pings Healthchecks.io so a silent dathomir pages.
        ++ [ ../modules/nixos/dathomir-heartbeat.nix ]
        # Daily freshness check across all five dathomir restic jobs.
        ++ [ ../modules/nixos/dathomir-backup-freshness.nix ]
        # T3 Code server: the Mac's desktop app links to this host as a remote
        # environment and runs agents here.
        ++ [
          ../modules/nixos/t3code.nix
          # Its user data — projects, threads, messages, attachments — is the part
          # of this host that cannot be recreated, so it goes to R2 like the rest.
          ../modules/nixos/t3code-restic.nix
        ];
      };
    };
}
