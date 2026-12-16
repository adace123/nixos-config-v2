{
  config,
  lib,
  pkgs,
  ...
}:
let
  hassDir = "/var/lib/hass";
  # Hardcoded USB by-id path: swapping the dongle (or a different port) breaks
  # this. Prefer a stable udev symlink and update here if the dongle is replaced.
  zigbeeDongle = "/dev/serial/by-id/usb-Itead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_V2_9aff399ca0f3ef1187f6bb1b6d9880ab-if00-port0";
  hacs = pkgs.fetchzip {
    url = "https://github.com/hacs/integration/releases/download/2.0.5/hacs.zip";
    hash = "sha256-iMomioxH7Iydy+bzJDbZxt6BX31UkCvqhXrxYFQV8Gw=";
    stripRoot = false;
  };
  # OpenID Connect login (Pocket ID) via hass-oidc-auth. The zip ships the
  # component files at its root, so stripRoot stays off and the store path
  # itself is copied to custom_components/auth_oidc below — same shape as
  # the hacs fetchzip above. The hash is the NAR of the *unpacked* tree
  # (fetchzip is recursive), not the zip file: GitHub's published asset
  # digest e5badaaa…47ccd is the flat file hash and will never verify here.
  authOidc = pkgs.fetchzip {
    url = "https://github.com/christiaangoossens/hass-oidc-auth/releases/download/v1.2.1/hass-oidc-auth.zip";
    hash = "sha256-zrOc7cRcME7v7dy4d+6kSyALdyKx+3LjetOc/cauN1c=";
    stripRoot = false;
  };
  # TTLock-based smart lock (e.g. NextLock + gateway) via hass-ttlock. The
  # release zip ships the component files at its root, so stripRoot stays off
  # and the store path itself is copied to custom_components/ttlock below —
  # same shape as the authOidc fetchzip above. The hash is the NAR of the
  # *unpacked* tree (fetchzip is recursive), not the zip file.
  ttlock = pkgs.fetchzip {
    url = "https://github.com/jbergler/hass-ttlock/releases/download/v0.17.1/ttlock.zip";
    hash = "sha256-hAWg1mlRspaXilDr4L5CO1VZuUjfCvPcvUj/fdsnfBo=";
    stripRoot = false;
  };
  # Local BLE control for TTLock-family locks (e.g. NextLock) via
  # ha-ttlock-ble. Same zip-root layout as the ttlock fetchzip above. The
  # manifest's ttlock-ble==0.3.3 pip requirement installs from PyPI into
  # the HA container at startup (writable /config/deps).
  ttlockBle = pkgs.fetchzip {
    url = "https://github.com/roquerodrigo/ha-ttlock-ble/releases/download/v3.12.0/ttlock_ble.zip";
    hash = "sha256-Y+IkvEIOtQZWwd+A0MEps5QO3/FR30vBrXwC6riRrLY=";
    stripRoot = false;
  };
  hassGenerated = pkgs.runCommand "hass-generated-config" { } ''
    mkdir -p $out/automations $out/scripts $out/scenes $out/car_scripts $out/dashboards $out/custom_components
    cp ${./automations/system-monitor-alerts.yaml} $out/automations/system-monitor-alerts.yaml
    cp ${./automations/front-door-light-motion.yaml} $out/automations/front-door-light-motion.yaml
    cp ${./automations/front-door-record.yaml} $out/automations/front-door-record.yaml
    cp ${./automations/front-door-purge.yaml} $out/automations/front-door-purge.yaml
    cp ${./automations/car-maintenance.yaml} $out/automations/car-maintenance.yaml
    cp ${./automations/hyundai-alerts.yaml} $out/automations/hyundai-alerts.yaml
    cp ${./automations/charge-6-battery.yaml} $out/automations/charge-6-battery.yaml
    cp ${./automations/workout-complete-notification.yaml} $out/automations/workout-complete-notification.yaml
    cp ${./automations/home-assistant-issue-alert.yaml} $out/automations/home-assistant-issue-alert.yaml
    cp ${./automations/backup-freshness.yaml} $out/automations/backup-freshness.yaml
    cp ${./automations/ring-health.yaml} $out/automations/ring-health.yaml
    cp ${./scripts/car-maintenance.yaml} $out/scripts/car-maintenance.yaml
    cp ${./dashboards/system.yaml} $out/dashboards/system.yaml
    cp ${./dashboards/ring.yaml} $out/dashboards/ring.yaml
    install -m0755 ${./car_scripts/car_rate.py} $out/car_scripts/car_rate.py
    cp -r ${./custom_components/google_health_workouts} $out/custom_components/google_health_workouts
  '';
in
{
  imports = [
    ./restic.nix
    ./ring-mqtt.nix
  ];

  sops.templates."hass-configuration.yaml" = {
    content =
      builtins.replaceStrings
        [
          "__TIME_ZONE__"
          "__EXTERNAL_DOMAIN__"
          "__ALEXA_NOTIFY_ME_API_KEY__"
          "__OIDC_CLIENT_ID__"
          "__OIDC_DISCOVERY_URL__"
        ]
        [
          config.time.timeZone
          config.sops.placeholder.home-assistant-external-domain
          config.sops.placeholder.alexa-notify-me-api-key
          config.sops.placeholder.oidc-client-id
          config.sops.placeholder.oidc-discovery-url
        ]
        (builtins.readFile ./configuration.yaml);
  };
  virtualisation = {
    oci-containers = {
      backend = "podman";
      containers.home-assistant = {
        # Digest-pinned, not `:latest`. The container runs with the host network
        # namespace and writes to /run/dbus, so an unreviewed upstream push must
        # never become a running service: bump the digest deliberately (podman
        # image inspect … --format '{{index .RepoDigests 0}}') and deploy.
        image = "ghcr.io/home-assistant/home-assistant@sha256:6785d1eca68747a524c156faae1b139ed415c07357386ae6fe17291986e59e82";
        autoStart = true;
        volumes = [
          "${hassDir}:/config"
          "/etc/localtime:/etc/localtime:ro"
          "/run/dbus:/run/dbus:ro"
          "/media:/media"
        ];
        environment.TZ = config.time.timeZone;
        extraOptions = [
          "--network=host"
          "--group-add=dialout"
        ];
      };
    };
  };

  systemd.services."podman-home-assistant" = {
    after = [ "mosquitto.service" ];
    requires = [ "mosquitto.service" ];
    serviceConfig = {
      # `always`, not `on-failure`: podman auto-update replaces the container by
      # stopping the unit, and if that is interrupted (it was, three times on
      # 2026-10-23 when the timer fired during the boot clock step) the unit was left
      # `failed` with nothing to bring it back. `always` restarts it from any exit;
      # an explicit `systemctl stop` is still honoured.
      Restart = lib.mkForce "always";
      RestartSec = "30s";
    };
  };

  # No container opts into `io.containers.autoupdate` any more — Home Assistant
  # and ring-mqtt are digest-pinned — so this timer no longer replaces running
  # software. It is kept for the image prune and so restic's `after
  # podman-auto-update.service` ordering stays stable. The boot-clock guards
  # below still matter: a missed OnCalendar window elapsing at boot is what once
  # stopped the whole stack.
  systemd.services."podman-auto-update" = {
    wants = [
      "network-online.target"
      "time-sync.target"
    ];
    after = [
      "network-online.target"
      "time-sync.target"
      "nix-gc.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.podman}/bin/podman auto-update";
      ExecStartPost = "${pkgs.podman}/bin/podman image prune -f";
    };
  };

  systemd.timers."podman-auto-update" = {
    wantedBy = [ "timers.target" ];
    wants = [ "time-sync.target" ];
    after = [ "time-sync.target" ];
    timerConfig = {
      OnCalendar = "Sun 04:00";
      Persistent = false;
      RandomizedDelaySec = "30m";
    };
  };

  systemd.tmpfiles.rules = [
    "d ${hassDir}/automations 0755 hass hass -"
    "d ${hassDir}/car_scripts 0755 hass hass -"
    "d ${hassDir}/scripts 0755 hass hass -"
    "d ${hassDir}/scenes 0755 hass hass -"
    "d ${hassDir}/dashboards 0755 hass hass -"
    "d ${hassDir}/.storage 0755 hass hass -"
    "d ${hassDir}/backups 0755 hass hass -"
    "d ${hassDir}/logs 0755 hass hass -"
    "d ${hassDir}/www 0755 hass hass -"
    "d ${hassDir}/custom_components 0755 hass hass -"
    "d /media 0755 hass hass -"
    "d /media/doorbell 0755 hass hass -"
  ];

  system.activationScripts.home-assistant-config = {
    text = ''
      mkdir -p ${hassDir}
      rm -rf ${hassDir}/automations
      mkdir -p ${hassDir}/automations
      cp -r ${hassGenerated}/automations/. ${hassDir}/automations/
      rm -rf ${hassDir}/scripts
      mkdir -p ${hassDir}/scripts
      cp -r ${hassGenerated}/scripts/. ${hassDir}/scripts/
      rm -rf ${hassDir}/scenes
      mkdir -p ${hassDir}/scenes
      cp -r ${hassGenerated}/scenes/. ${hassDir}/scenes/
      rm -rf ${hassDir}/dashboards
      mkdir -p ${hassDir}/dashboards
      cp -r ${hassGenerated}/dashboards/. ${hassDir}/dashboards/
      chown -R hass:hass ${hassDir}/dashboards
      install -m0755 ${hassGenerated}/car_scripts/car_rate.py ${hassDir}/car_scripts/car_rate.py
      chown hass:hass ${hassDir}/car_scripts/car_rate.py
      if [ ! -e ${hassDir}/automations.yaml ]; then
        printf '[]\n' > ${hassDir}/automations.yaml
      fi
      chown hass:hass ${hassDir}/automations.yaml
      chmod 0644 ${hassDir}/automations.yaml
      # The UI writes here, and configuration.yaml now includes both files.
      # Seed them so the first UI-created script/scene has something to load,
      # and so HA's config check never sees an !include of a missing file.
      if [ ! -e ${hassDir}/scripts.yaml ]; then
        printf '{}\n' > ${hassDir}/scripts.yaml
      fi
      chown hass:hass ${hassDir}/scripts.yaml
      chmod 0644 ${hassDir}/scripts.yaml
      if [ ! -e ${hassDir}/scenes.yaml ]; then
        printf '[]\n' > ${hassDir}/scenes.yaml
      fi
      chown hass:hass ${hassDir}/scenes.yaml
      chmod 0644 ${hassDir}/scenes.yaml
      # Seed the backup marker only when it is missing. The restic job advances
      # it after a successful snapshot; the backup-freshness automation treats a
      # missing file as "never succeeded". Seeding at activation gives a fresh
      # deploy one full 03:30 window before that can page, without ever moving a
      # timestamp that a later failed backup left behind.
      if [ ! -e ${hassDir}/.backup-status ]; then
        ${pkgs.coreutils}/bin/date -u +%Y-%m-%dT%H:%M:%SZ > ${hassDir}/.backup-status
      fi
      ${pkgs.coreutils}/bin/chown hass:hass ${hassDir}/.backup-status
      ${pkgs.coreutils}/bin/install -Dm644 ${
        config.sops.templates."hass-configuration.yaml".path
      } ${hassDir}/configuration.yaml
      mkdir -p ${hassDir}/.storage ${hassDir}/backups ${hassDir}/logs ${hassDir}/www ${hassDir}/custom_components
      ${pkgs.findutils}/bin/find ${hassDir}/custom_components -maxdepth 1 -type f -delete
      rm -rf ${hassDir}/custom_components/hacs ${hassDir}/custom_components/hacs_frontend ${hassDir}/custom_components/__pycache__
      cp -r ${hacs} ${hassDir}/custom_components/hacs
      rm -rf ${hassDir}/custom_components/auth_oidc
      cp -r ${authOidc} ${hassDir}/custom_components/auth_oidc
      chown -R hass:hass ${hassDir}/custom_components/auth_oidc
      rm -rf ${hassDir}/custom_components/ttlock
      cp -r ${ttlock} ${hassDir}/custom_components/ttlock
      chown -R hass:hass ${hassDir}/custom_components/ttlock
      rm -rf ${hassDir}/custom_components/ttlock_ble
      cp -r ${ttlockBle} ${hassDir}/custom_components/ttlock_ble
      chown -R hass:hass ${hassDir}/custom_components/ttlock_ble
      rm -rf ${hassDir}/custom_components/google_health_workouts
      cp -r ${hassGenerated}/custom_components/google_health_workouts ${hassDir}/custom_components/google_health_workouts
      chown -R hass:hass ${hassDir}/custom_components/google_health_workouts
    '';
    deps = [
      "users"
      "setupSecrets"
    ];
  };

  # HA listens on 0.0.0.0 because the container shares the host network
  # namespace (device discovery needs it), but nothing outside the tailnet may
  # reach it: Caddy proxies 127.0.0.1:8123, trustedInterfaces covers tailscale0,
  # and LAN clients use the Caddy vhost. Opening 8123 here exposed the hub in
  # cleartext on every interface — including global IPv6 when the ISP delegates
  # a prefix — which contradicts the tailnet-only DNS design. See
  # docs/home-assistant.md#accessing-home-assistant.
  #
  # TP-Link Kasa/Tapo discovery (python-kasa): broadcasts go out on UDP 9999/20002,
  # but devices reply to the source's ephemeral port (modern python-kasa binds a
  # random port, and broadcast replies aren't matched by conntrack ESTABLISHED).
  # Open both the discovery port and the Linux ephemeral range inbound.
  #
  # WiZ (pywizlight) is the other way round: it *binds* 38899 for the discovery
  # broadcast socket and 38900 for push updates (LISTEN_PORT), so bulbs unicast
  # back to those fixed ports. Neither falls inside the ephemeral range, and with
  # `--network=host` the host netfilter sees the replies — without both ports open
  # the bulb is never discovered and state only ever lags behind polling.
  networking.firewall.allowedUDPPorts = [
    9999
    38899
    38900
  ];
  networking.firewall.allowedUDPPortRanges = [
    {
      from = 32768;
      to = 60999;
    }
  ];

  users.users.hass = {
    isSystemUser = true;
    description = "Home Assistant user";
    group = "hass";
    extraGroups = [
      "dialout"
      "gpio"
      "i2c"
    ];
    home = hassDir;
    shell = pkgs.bash;
  };

  users.groups.hass = { };

  services.mosquitto = {
    enable = true;
    listeners = [
      {
        port = 1883;
        address = "127.0.0.1";
        acl = [
          "topic readwrite #"
          "pattern readwrite #"
        ];
        omitPasswordAuth = true;
        settings = {
          allow_anonymous = true;
          max_connections = -1;
          protocol = "mqtt";
        };
      }
    ];
  };

  services.zigbee2mqtt = {
    enable = true;
    settings = {
      homeassistant.enabled = true;
      permit_join = false;
      mqtt = {
        base_topic = "zigbee2mqtt";
        # 127.0.0.1, not `localhost`: on these hosts `localhost` resolves to ::1
        # only, and mosquitto listens on `listener 1883 127.0.0.1`, so
        # `mqtt://localhost:1883` fails with `ECONNREFUSED ::1:1883` whenever the
        # resolver picks IPv6 — which is how the coordinator came up dead on boot
        # with the unit reported active (coruscant, 2026-10-23).
        server = "mqtt://127.0.0.1:1883";
      };
      serial = {
        port = zigbeeDongle;
        adapter = "ember";
      };
      frontend.port = 8091;
    };
  };

  # Keep the coordinator alive across boots. The nixpkgs module hardens this unit
  # with `DevicePolicy = "closed"` plus `DeviceAllow = <the by-id path>`, and
  # systemd resolves that path when it *loads* the unit — which at boot happens
  # before udev has published /dev/serial/by-id/. The closed policy then denies
  # the port with EPERM for the rest of the boot, but zigbee2mqtt stays alive in
  # that broken state, so `Restart = on-failure` never fires and the Zigbee
  # network is silently dead while systemd still reports the unit `active`
  # (coruscant, 2026-10-23: `Failed to init port: Operation not permitted`,
  # HOST_FATAL_ERROR, nothing on 8091; a manual restart fixed it). Opening the
  # device cgroup avoids the race entirely; the module's other sandboxing
  # (PrivateUsers, ProtectSystem=strict, syscall filter) is untouched.
  systemd.services.zigbee2mqtt = {
    # The module only orders this after network.target, but zigbee2mqtt exits
    # rather than retrying when MQTT is unreachable ("MQTT failed to connect,
    # exiting"). At boot mosquitto comes up a second or two later, so the
    # coordinator died on every boot while the unit stayed put in a broken
    # state (coruscant, 2026-10-23).
    after = [ "mosquitto.service" ];
    requires = [ "mosquitto.service" ];
    serviceConfig = {
      DevicePolicy = lib.mkForce "auto";
      DeviceAllow = lib.mkForce [ ];
    };
  };

  # Disabled: upstream ESPHome removed the built-in dashboard, but nixpkgs'
  # module still execs `esphome dashboard`, so the unit exits 1 every ~2s and
  # systemd restarts it forever (the restart counter reached 250 on coruscant's
  # last boot — pure process churn for a service that cannot start). Run ESPHome
  # Device Builder (as a podman container beside HA) if the UI is wanted again.
  services.esphome = {
    enable = false;
  };

  environment.systemPackages = with pkgs; [
    nmap
    iputils
    net-tools
    usbutils
    lsof
    bluez
    bluez-tools
    i2c-tools
    wiringpi
  ];
}
