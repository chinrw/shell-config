{
  lanAddress,
  lanSocksUdp ? true,
}:
{
  config,
  lib,
  pkgs,
  username,
  ...
}:
let
  mihomoLib = import ../../lib/mihomo.nix;
  providerDir = "/var/lib/mihomo-providers";
  providerPath = "${providerDir}/sub.yaml";

  proxySwitch = mihomoLib.mkProxySwitch {
    inherit pkgs providerPath;
    baseConfig = config.sops.templates."mihomo.yaml".path;
    secretPath = config.sops.secrets."clash/controller_secret".path;
    providerMode = "0640";
  };

  prepareGeodata = pkgs.writeShellScript "mihomo-prepare-geodata" ''
    set -eu
    ln -sfn ${pkgs.xray-rules-dat}/share/v2ray/geoip.dat /var/lib/mihomo/geoip.dat
    ln -sfn ${pkgs.xray-rules-dat}/share/v2ray/geosite.dat /var/lib/mihomo/geosite.dat
  '';
in
{
  sops = {
    secrets."clash/controller_secret" = {
      sopsFile = ../../secrets/clash.yaml;
      key = "controller_secret";
      owner = username;
      mode = "0400";
    };

    templates."mihomo.yaml" = {
      owner = "root";
      group = "mihomo";
      mode = "0440";
      restartUnits = [ "mihomo.service" ];
      content = mihomoLib.mkConfig {
        secretPlaceholder = config.sops.placeholder."clash/controller_secret";
        inherit providerPath lanAddress lanSocksUdp;
        hosts = (import ../../lib/home-web.nix).hosts;
        enableTproxy = true;
        enableSniffer = true;
        blockedSelfCidrs = [
          "172.17.0.1/32"
          "192.168.0.231/32"
          "192.168.0.240/32"
          "192.168.0.241/32"
          "100.67.38.92/32"
          "100.106.89.118/32"
          "fd7a:115c:a1e0::313b:265d/128"
          "fd7a:115c:a1e0::2635:5976/128"
        ];
      };
    };
  };

  users.users.mihomo = {
    isSystemUser = true;
    group = "mihomo";
  };
  users.groups.mihomo = { };
  users.users.${username}.extraGroups = [ "mihomo" ];

  # Setgid (2750) ensures atomic temp files written by chin39 inherit group mihomo.
  systemd.tmpfiles.rules = [
    "d ${providerDir} 2750 ${username} mihomo -"
    "f ${providerPath} 0640 ${username} mihomo - proxies: []"
  ];

  environment.systemPackages = [ proxySwitch ];

  services.mihomo = {
    enable = true;
    package = pkgs.mihomo;
    configFile = config.sops.templates."mihomo.yaml".path;
  };

  systemd.services.mihomo = {
    wants = [ "xray.service" ];
    after = [ "xray.service" ];
    environment.SAFE_PATHS = providerDir;
    serviceConfig = {
      # Static system user lets chin39 update providerPath via group permissions without sudo.
      DynamicUser = lib.mkForce false;
      User = "mihomo";
      Group = "mihomo";
      StateDirectory = "mihomo";
      StateDirectoryMode = "0700";
      ExecStartPre = [
        "${prepareGeodata}"
        "${lib.getExe proxySwitch} render-config \${CREDENTIALS_DIRECTORY}/config.yaml /var/lib/mihomo/config.yaml"
      ];
      ExecStart = lib.mkForce "${lib.getExe pkgs.mihomo} -d /var/lib/mihomo -f /var/lib/mihomo/config.yaml";
      # Transparent UDP replies bind privileged remote source ports (53/443), requiring both caps.
      AmbientCapabilities = lib.mkForce [
        "CAP_NET_ADMIN"
        "CAP_NET_BIND_SERVICE"
      ];
      CapabilityBoundingSet = lib.mkForce [
        "CAP_NET_ADMIN"
        "CAP_NET_BIND_SERVICE"
      ];
      PrivateUsers = lib.mkForce false;
      # Go's netlink route lookup during DIRECT UDP dials requires AF_NETLINK;
      # the upstream module only includes it when tunMode is enabled.
      RestrictAddressFamilies = lib.mkForce "AF_INET AF_INET6 AF_NETLINK";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  systemd.services.dnscrypt-proxy = {
    wants = [ "mihomo.service" ];
    after = [ "mihomo.service" ];
  };
  systemd.services.docker = {
    wants = [ "mihomo.service" ];
    after = [ "mihomo.service" ];
  };
  systemd.services.nix-daemon = {
    wants = [ "mihomo.service" ];
    after = [ "mihomo.service" ];
  };

  systemd.services.mihomo-daily-reset = {
    description = "Reset mihomo EGRESS selector back to XRAY";
    after = [ "mihomo.service" ];
    unitConfig = {
      StartLimitBurst = 3;
      StartLimitIntervalSec = 60;
    };
    serviceConfig = {
      User = username;
      ExecStart = "${lib.getExe proxySwitch} reset";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  systemd.timers.mihomo-daily-reset = {
    description = "Daily 02:00 reset of mihomo EGRESS back to XRAY";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 02:00:00";
      Persistent = true;
    };
  };
}
