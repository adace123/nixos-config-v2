# Single source of truth for the binary cache configuration.
# Imported by modules/nixos/server-common.nix and modules/home/nix.nix (and
# duplicated literally in flake.nix's nixConfig, which cannot evaluate imports).
# Add or remove caches here only; check-nix-caches-sync enforces parity.
{
  extra-substituters = [
    "https://cache.numtide.com"
    "https://cache.nixos.org"
    "https://nix-community.cachix.org"
    "https://nixos-raspberrypi.cachix.org"
  ];
  extra-trusted-public-keys = [
    "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    "nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
  ];
}
