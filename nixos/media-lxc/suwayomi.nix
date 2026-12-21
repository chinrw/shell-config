{ config, pkgs, ... }:
let
  downloads = "/mnt/data/harmony/suwayomi";
  suwayomiServer = pkgs.suwayomi-server.overrideAttrs (
    finalAttrs: _prevAttrs: {
      version = "2.4.2373";
      src = pkgs.fetchurl {
        url = "https://github.com/Suwayomi/Suwayomi-Server/releases/download/v${finalAttrs.version}/Suwayomi-Server-v${finalAttrs.version}.jar";
        hash = "sha256-3QXVI8x4W3rPkMn+rAvITFPV+zr1qyozZTZG4gduUhc=";
      };
    }
  );
in
{
  services.suwayomi-server = {
    enable = true;
    package = suwayomiServer;
    openFirewall = false;
    settings.server = {
      ip = "127.0.0.1";
      port = 4567;
      initialOpenInBrowserEnabled = false;
      systemTrayEnabled = false;
      downloadsPath = downloads;
      downloadAsCbz = true;
      autoDownloadNewChapters = true;
      # Shuku tracks reading progress separately. Neither library updates nor
      # downloads should depend on Suwayomi's read state.
      excludeEntryWithUnreadChapters = false;
      globalUpdateInterval = 12.0;
      excludeUnreadChapters = false;
      excludeNotStarted = false;
      excludeCompleted = true;
      # Keep both keys aligned: nixpkgs emits extensionRepos by default, while
      # Suwayomi v2.4+ migrates extensionRepos into extensionStores and supports
      # Mihon v2 protobuf repos (index.pb).
      extensionRepos = [
        "https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb"
      ];
      extensionStores = [
        "https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb"
      ];
      socksProxyEnabled = true;
      socksProxyVersion = 5;
      socksProxyHost = "127.0.0.1";
      socksProxyPort = "10808";
    };
  };

  # tmpfiles requires the shared parent's owner. UID 987 is Hermes on the
  # idmapped ZFS mount; protected_hardlinks requires read/write on new CBZs.
  # The setgid directory keeps linked chapters readable by Shuku (users).
  systemd.tmpfiles.rules = [
    "d ${downloads} 2770 chin39 users -"
    "a ${downloads} - - - - u::rwx,u:suwayomi:rwx,u:987:r-x,g::---,m::rwx,o::---,d:u::rwx,d:u:987:rwx,d:g::r-x,d:m::rwx,d:o::---"
  ];

  systemd.services.suwayomi-server = {
    unitConfig.RequiresMountsFor = [ downloads ];
    wants = [ "mihomo.service" ];
    after = [ "mihomo.service" ];
    environment = config.networking.proxy.envVars;
  };
}
