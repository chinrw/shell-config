{
  config,
  inputs,
  username,
  ...
}:

# The units come from the stocks repository's nix/module.nix, which its CI
# mirrors to helper-module; this file holds only what is specific to this host.
{
  imports = [ inputs.helper-module.nixosModules.stocks ];

  # Read-only deploy key for the private repository; the updater fetches the
  # deploy/production branch with it.
  sops.secrets.stocks-deploy-key = {
    sopsFile = ../../secrets/stocks-deploy-key;
    format = "binary";
    owner = username;
    mode = "0400";
  };

  # Server-only API keys (such as search providers or COMMANDCODE_API_KEY)
  # loaded by stocks-server via EnvironmentFile.
  sops.secrets.stocks-environment = {
    sopsFile = ../../secrets/stocks.env;
    format = "dotenv";
    key = "";
    mode = "0400";
    restartUnits = [ "stocks-server.service" ];
  };

  services.stocks = {
    enable = true;
    user = username;
    # web.nix serves this name through caddy.
    allowedOrigins = [ "https://stocks.home.midashood.top" ];
    deployKeyFile = config.sops.secrets.stocks-deploy-key.path;
    environmentFile = config.sops.secrets.stocks-environment.path;
    # The coding-agent CLIs come from the user's Home Manager profile.
    path = [
      "/home/${username}/.nix-profile"
      "/run/current-system/sw"
    ];
    environment = {
      PROXY = config.networking.proxy.default;
      # baostock rejects this host with a permanent blacklist error.
      RESILIENCE_DISABLED_SOURCES = "baostock";
    };
  };
}
