# Shared Caddy reverse-proxy module with Cloudflare DNS-01 ACME certificates.
#
# Vhosts are declared via `figtreelab.caddy.vhosts` so domain names stay in
# each host's sops secrets (never literal in the Nix store). The Cloudflare DNS
# plugin build lives in nix-caddy.nix.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.figtreelab.caddy;
  domainSecrets = map (v: v.domainSecret) cfg.vhosts;
  renderVhost = v: ''
    ${lib.optionalString (v.comment != null) "# ${v.comment}\n"}${
      config.sops.placeholder.${v.domainSecret}
    } {
      reverse_proxy ${v.upstream}
    }
  '';
in
{
  options.figtreelab.caddy.vhosts = lib.mkOption {
    type = lib.types.listOf (
      lib.types.submodule {
        options = {
          domainSecret = lib.mkOption {
            type = lib.types.str;
            description = "Sops secret name holding the vhost domain name.";
          };
          upstream = lib.mkOption {
            type = lib.types.str;
            description = "Local upstream address to reverse_proxy to (e.g. 127.0.0.1:8123).";
          };
          comment = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional comment emitted above the vhost block.";
          };
        };
      }
    );
    default = [ ];
    description = "Tailnet-only Caddy vhosts backed by sops-held domain secrets.";
  };

  config = lib.mkIf (cfg.vhosts != [ ]) {
    # Restart Caddy when any secret value rotates (sops-nix handles value
    # changes via restartUnits, while caddyfile-source below handles edits to
    # the rendered template structure).
    sops.secrets = {
      cloudflare-api-key.restartUnits = [ "caddy.service" ];
    }
    // lib.genAttrs domainSecrets (_: {
      restartUnits = [ "caddy.service" ];
    });

    sops.templates."caddy-env" = {
      content = ''
        CLOUDFLARE_API_TOKEN=${config.sops.placeholder.cloudflare-api-key}
      '';
      owner = "caddy";
      group = "caddy";
      mode = "0400";
    };

    sops.templates."caddyfile" = {
      content = ''
        {
          acme_dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }

        ${lib.concatMapStringsSep "\n" renderVhost cfg.vhosts}'';
      owner = "caddy";
      group = "caddy";
      mode = "0400";
    };

    services.caddy = {
      enable = true;
      # No `openFirewall`: every vhost name resolves to a tailnet address and
      # `trustedInterfaces = [ "tailscale0" ]` (server-common.nix) is the only
      # path in. Opening 80/443 would expose tailnet-only vhosts on LAN/IPv6.
      configFile = config.sops.templates."caddyfile".path;
      # Shared Cloudflare DNS plugin build — see nix-caddy.nix.
      package = import ../../nix-caddy.nix { inherit pkgs; };
      environmentFile = config.sops.templates."caddy-env".path;
    };

    systemd.services.caddy.restartTriggers = [
      (pkgs.writeText "caddyfile-source" config.sops.templates."caddyfile".content)
    ];
  };
}
