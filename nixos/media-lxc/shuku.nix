{ config, inputs, ... }:
{
  imports = [ inputs.shuku.nixosModules.default ];

  # Library directories require the users group for reading and file deletion
  # when allowFileDeletion is enabled.
  users.users.shuku.extraGroups = [ "users" ];

  # Keep console settings in each database so restarts preserve UI changes.
  services.shuku = {
    enable = true;
    instances.doujinshi = {
      libraryDir = "/mnt/data/harmony/本子";
      dataDir = "/var/lib/shuku/doujinshi";
      listenAddress = "192.168.0.231";
      port = 3002;
      openFirewall = true;
      allowFileDeletion = true;
      environment = config.networking.proxy.envVars;
      upscale.enable = true;
    };
    instances.manga = {
      libraryDir = "/mnt/data/harmony/漫画";
      dataDir = "/var/lib/shuku/manga";
      listenAddress = "192.168.0.231";
      port = 3003;
      openFirewall = true;
      allowFileDeletion = true;
      environment = config.networking.proxy.envVars;
      upscale.enable = true;
    };
  };
}
