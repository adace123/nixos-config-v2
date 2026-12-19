# Settings shared by every NixOS server host (Raspberry Pi nodes and dathomir):
# SSH, accounts, Nix store/GC defaults, Tailscale, firewall baseline, journald
# size caps, zram swap, and timezone.
#
# Pi-specific networking/RTC/mDNS/stampede ordering stays in common.nix;
# VPS-specific disk layout and services stay in hosts/dathomir/configuration.nix.
{
  host,
  lib,
  ...
}:
let
  caches = import ../../nix-caches.nix;
in
{
  system.stateVersion = "24.11";

  # Enable SSH (key-only).
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };
  users.users.root.openssh.authorizedKeys.keys = host.sshPublicKeys or [ ];
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = host.sshPublicKeys or [ ];
  };
  # Wheel users don't need a password for sudo (single-operator hosts).
  security.sudo.wheelNeedsPassword = false;

  nix = {
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
    settings = {
      auto-optimise-store = true;
      # Single source of truth: nix-caches.nix (also used by modules/home/nix.nix
      # and duplicated in flake.nix's literal nixConfig).
      inherit (caches) extra-substituters;
      inherit (caches) extra-trusted-public-keys;
    };
  };

  # Trust the tailnet interface so tailnet-only services (e.g. Caddy :443) are
  # reachable without opening ports on LAN or public interfaces.
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  time.timeZone = "America/Los_Angeles";

  # Persistent journald bounded in both age and size so chatty services cannot
  # exhaust the root filesystem (coruscant's journal reached 2.1G in Oct 2026).
  services.journald.settings.Journal = {
    Storage = "persistent";
    MaxRetentionSec = "1month";
    SystemMaxUse = "512M";
    SystemKeepFree = "1G";
  };

  # Compressed RAM swap to absorb transient memory spikes (e.g. builds, HA).
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  # Tailscale from nixpkgs (1.106.4+, includes ML-KEM-768 hybrid WireGuard
  # handshakes). Exit-node advertisement and any per-host subnet routes live in
  # extraSetFlags because nixpkgs only runs `tailscale up` (extraUpFlags) when
  # the node has no preserved /var/lib/tailscale identity.
  services.tailscale = {
    enable = true;
    openFirewall = true;
    useRoutingFeatures = "server";
    extraSetFlags = [
      "--advertise-exit-node"
    ]
    ++ lib.optional (
      host.tailscaleSubnetRoutes or [ ] != [ ]
    ) "--advertise-routes=${lib.concatStringsSep "," host.tailscaleSubnetRoutes}";
  };
}
