{ config, inputs, ... }:
{
  imports = [ inputs.shiome.nixosModules.default ];

  services.shiome = {
    enable = true;
    host = "127.0.0.1";
    port = 3845;
    stateDir = "/var/lib/shiome";
    dynamicUser = false;
    openFirewall = false;
    telegramDownloadsDir = "/mnt/data/Downloads/Telegram";
    supplementaryGroups = [ "users" ];
    environment = config.networking.proxy.envVars // {
      SHIOME_SUWAYOMI_URL = "http://127.0.0.1:4567";
      SHIOME_SUWAYOMI_WEB_URL = "https://suwayomi.home.midashood.top";
    };
  };

  systemd.services.shiome = {
    wants = [
      "mihomo.service"
      "suwayomi-server.service"
    ];
    after = [
      "mihomo.service"
      "suwayomi-server.service"
    ];
  };
}
