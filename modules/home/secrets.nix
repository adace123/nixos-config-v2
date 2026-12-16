{
  config,
  host,
  lib,
  ...
}:

let
  sopsAgent = "org.nix-community.home.sops-nix";
in
{
  # sops-nix home-manager: decrypt this host's secrets with its per-host age
  # key. The private key lives at ~/.config/sops/age/keys.txt and matches the
  # host recipient in .sops.yaml; secrets are read from secrets/<host>.yaml.
  sops.defaultSopsFile = ../../secrets/${host.hostName}.yaml;
  sops.age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

  # sops-nix reloads the agent on every activation with `launchctl bootout`
  # followed immediately by `launchctl bootstrap`. On macOS 26+ a bootout of a
  # *running* job only starts its teardown (`scheduling cleanup in 5 sec`), so
  # the bootstrap that follows races it and launchd answers `Bootstrap failed:
  # 5: Input/output error` (37: operation already in progress), which aborts
  # the whole activation. That is reachable whenever home-manager's
  # `setupLaunchAgents` has just (re)started the job — its RunAtLoad script
  # imports secrets for ~150 ms — e.g. when a nix-darwin update rewrites every
  # plist. Restart the loaded job in place instead: `kickstart -k` needs no
  # unload, and only an agent that is not loaded at all is bootstrapped from
  # the plist `setupLaunchAgents` has just installed.
  home.activation.sops-nix = lib.mkForce (
    lib.hm.dag.entryAfter [ "setupLaunchAgents" ] ''
      domain="gui/$(id -u)"
      if /bin/launchctl print "$domain/${sopsAgent}" >/dev/null 2>&1; then
        $DRY_RUN_CMD /bin/launchctl kickstart -k "$domain/${sopsAgent}"
      else
        $DRY_RUN_CMD /bin/launchctl bootstrap "$domain" ${config.home.homeDirectory}/Library/LaunchAgents/${sopsAgent}.plist
      fi
    ''
  );
}
