{
  config,
  lib,
  pkgs,
  username,
  ...
}:
let
  mihomoLib = import ../lib/mihomo.nix;
  stateDir = "/Users/${username}/.local/state/mihomo";
  providerPath = "${stateDir}/providers/sub.yaml";
  mihomoConfig = config.sops.templates."mihomo.yaml".path;

  proxySwitch = mihomoLib.mkProxySwitch {
    inherit pkgs providerPath;
    baseConfig = mihomoConfig;
    secretPath = config.sops.secrets."clash/controller_secret".path;
  };

  mihomoLauncher = pkgs.writeShellScript "mihomo-wait-config" ''
    set -eu
    unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY

    state_dir=${lib.escapeShellArg stateDir}
    provider=${lib.escapeShellArg providerPath}
    cfg=${lib.escapeShellArg mihomoConfig}

    mkdir -p -m 0700 "$state_dir" "$state_dir/providers"
    [ -e "$provider" ] || { printf 'proxies: []\n' > "$provider"; chmod 0600 "$provider"; }

    ln -sfn ${pkgs.xray-rules-dat}/share/v2ray/geoip.dat "$state_dir/geoip.dat"
    ln -sfn ${pkgs.xray-rules-dat}/share/v2ray/geosite.dat "$state_dir/geosite.dat"

    until [ -r "$cfg" ]; do sleep 1; done
    ${lib.getExe proxySwitch} render-config "$cfg" "$state_dir/config.yaml"
    exec ${pkgs.mihomo}/bin/mihomo -d "$state_dir" -f "$state_dir/config.yaml"
  '';
in
{
  sops = {
    secrets."clash/controller_secret" = {
      sopsFile = ../secrets/clash.yaml;
      key = "controller_secret";
      owner = username;
      mode = "0400";
    };

    templates."mihomo.yaml" = {
      owner = username;
      mode = "0400";
      content = mihomoLib.mkConfig {
        secretPlaceholder = config.sops.placeholder."clash/controller_secret";
        inherit providerPath;
        dnsListen = "127.0.0.1:1053";
        hosts = (import ../lib/home-web.nix).hosts;
      };
    };
  };

  environment.systemPackages = [
    pkgs.mihomo
    proxySwitch
  ];

  launchd.daemons.mihomo = {
    serviceConfig = {
      ProgramArguments = [ "${mihomoLauncher}" ];
      RunAtLoad = true;
      KeepAlive = true;
      UserName = username;
      ProcessType = "Background";
      StandardOutPath = "/Users/${username}/Library/Logs/mihomo.out.log";
      StandardErrorPath = "/Users/${username}/Library/Logs/mihomo.err.log";
    };
  };

  # Render sops secrets and restart xray/mihomo before Homebrew activation (mkBefore = 500) uses :10809.
  system.activationScripts.homebrew.text = lib.mkOrder 400 ''
    ${config.system.activationScripts.postActivation.text}
    /bin/launchctl kickstart -k system/org.nixos.xray
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      /usr/bin/nc -z -w 1 127.0.0.1 20808 >/dev/null 2>&1 && break
      /bin/sleep 0.5
    done
    /bin/launchctl kickstart -k system/org.nixos.mihomo
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      /usr/bin/nc -z -w 1 127.0.0.1 10809 >/dev/null 2>&1 && break
      /bin/sleep 0.5
    done
  '';
}
