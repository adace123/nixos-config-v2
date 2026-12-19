# Settings shared by the Raspberry Pi / Turing Pi NixOS hosts.
# Host-agnostic server defaults (SSH, Nix/GC, Tailscale, journald, zram,
# timezone) live in ./server-common.nix.
{
  imports = [
    ./server-common.nix
  ];

  # Automatic updates are DISABLED: `system.autoUpgrade.flags = ["--flake" ".#<host>"]`
  # resolves relative to the host's working directory, but the flake source only
  # exists on the development Mac, so nixos-upgrade failed nightly with
  # "could not find a flake.nix". If unattended upgrades are ever wanted again,
  # point `system.autoUpgrade.flake` at a real flake source (e.g. a git URL) that
  # the host can actually fetch. See docs/nixos.md.

  # Boot-time stampede control. The Pi hosts have no RTC, so they boot months in the
  # past and chrony then steps the clock forward; every missed OnCalendar timer
  # elapses at once. On 2026-10-23 that started nix-gc, fstrim, the restic backup and
  # its check, logrotate, podman-prune and podman auto-update within a second of each
  # other on a Pi 4 — and podman auto-update stopping Home Assistant is what took the
  # services down. Ordering the heavy oneshots after time-sync.target keeps them off
  # a bogus clock, and the `after` chains make systemd run them serially rather than
  # concurrently. `Persistent = true` is deliberately left alone on the timers: a
  # skipped backup is worse than a busy minute.
  systemd.services.logrotate = {
    wants = [ "time-sync.target" ];
    after = [ "time-sync.target" ];
  };
  systemd.services.nix-gc = {
    wants = [ "time-sync.target" ];
    after = [
      "time-sync.target"
      "logrotate.service"
    ];
  };

  # Nix build parallelism default (overridden down to 1/2 by piLocalBuildModule
  # in flake-parts/nixos.nix on 4 GB Pi 4 hosts).
  nix.settings = {
    max-jobs = 4;
    cores = 4;
  };

  # Networking — DHCP on all interfaces
  networking.useDHCP = true;

  # Allow mDNS for local discovery (tailscale0 is trusted in server-common.nix)
  networking.firewall = {
    enable = true;
    allowedUDPPorts = [ 5353 ];
  };

  # mDNS / Avahi for local service discovery
  services.avahi = {
    enable = true;
    publish = {
      enable = true;
      workstation = true;
      addresses = true;
      domain = true;
    };
  };

  # Keep the clock in step, and make it step hard at boot. The Pi hosts have no
  # RTC, so they come up on a bogus date until NTP corrects them; while the clock
  # is wrong every TLS handshake fails (certificates look not-yet-valid), which
  # takes Tailscale down with it and makes the host unreachable on the tailnet
  # even though its LAN is fine. ntpd only slews, so a freshly booted box could
  # sit unreachable for minutes; chrony steps the clock on its first few updates.
  # See .pi/plans/coruscant-unresponsive-diagnosis.md
  services.chrony = {
    enable = true;
    servers = [ "pool.ntp.org" ];
    extraConfig = "makestep 1.0 3";
  };

  # Enable log rotation
  services.logrotate.enable = true;
}
