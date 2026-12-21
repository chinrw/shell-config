{ config, ... }:
{
  imports = [ ../services/browser-agent.nix ];

  # Browser profiles and shared filesystem ACLs depend on these numeric IDs.
  users.groups.hermes.gid = 985;
  users.users.hermes = {
    isSystemUser = true;
    uid = 987;
    group = "hermes";
    home = "/var/lib/hermes";
    createHome = true;
  };

  services.browser-agent = {
    enable = true;
    listenAddress = "192.168.0.240";
    uid = config.users.users.hermes.uid;
    # Bridged containers on this host need the proxy for outbound connections.
    proxy = "http://192.168.0.240:10809";

    # Separate profiles keep CDP authority, profile locks and restarts independent.
    instances = {
      southplus = {
        # Hermes consumers depend on this historical container name.
        containerName = "browser-agent";
        profileDir = "/var/lib/hermes/workspace/southplus_browser_profile";
        runtimeDir = "/var/lib/hermes/workspace/browser-agent-runtime";
        cdpPort = 9222;
        novncPort = 6080;
        cdpAllowedSources = [ "192.168.0.243" ];
      };
      baidu = {
        containerName = "browser-agent-baidu";
        profileDir = "/var/lib/hermes/home/baidu-share-transfer/.baidu-profile";
        runtimeDir = "/var/lib/hermes/home/baidu-share-transfer/browser-agent-runtime";
        cdpPort = 9322;
        novncPort = 6081;
        cdpAllowedSources = [ "192.168.0.243" ];
      };
      general = {
        containerName = "browser-agent-general";
        profileDir = "/var/lib/hermes/workspace/general_browser_profile";
        runtimeDir = "/var/lib/hermes/workspace/browser-agent-general-runtime";
        cdpPort = 9422;
        novncPort = 6082;
        cdpAllowedSources = [
          "192.168.0.231"
          "192.168.0.242"
          "192.168.0.243"
        ];
        proxyBypass = [ "192.168.0.242" ];
      };
      oracle = {
        containerName = "browser-agent-oracle";
        profileDir = "/var/lib/hermes/workspace/oracle_browser_profile";
        runtimeDir = "/var/lib/hermes/workspace/browser-agent-oracle-runtime";
        cdpPort = 9522;
        novncPort = 6083;
        cdpAllowedSources = [ "192.168.0.242" ];
      };
    };
  };
}
