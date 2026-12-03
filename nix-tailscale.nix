# Tailscale 1.106.3, the first release whose WireGuard handshakes add the
# ML-KEM-768 hybrid post-quantum KEM (client capability 152, negotiated per
# peer; no flag). nixpkgs still pins 1.104.x, so keep this override until the
# pinned nixpkgs catches up, then delete this file and the package line in
# modules/nixos/common.nix. Patches are dropped because the two nixpkgs carries
# (PRs #22160 and #21906) are upstream in 1.106.3.
{ pkgs }:
pkgs.tailscale.overrideAttrs (_: {
  version = "1.106.3";
  src = pkgs.fetchFromGitHub {
    owner = "tailscale";
    repo = "tailscale";
    tag = "v1.106.3";
    hash = "sha256-xdNOzdp+ZI4y2zL4nYnvccFxq/cchQ+S3AG3Qwyf2/w=";
  };
  patches = [ ];
  vendorHash = "sha256-OtxkMh/cpH2wN0+yThIRCVgtTwzK7rCqDl0LDgrVEYg=";
})
