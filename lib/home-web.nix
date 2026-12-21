let
  zone = "home.midashood.top";
  lanAddress = "192.168.0.241";
  backends = {
    hermes = "192.168.0.243:9120";
    openlist = "127.0.0.1:5244";
    jellyfin = "127.0.0.1:8096";
    kikoeru = "127.0.0.1:8888";
    stocks = "127.0.0.1:5002";
    suwayomi = "127.0.0.1:4567";
    shiome = "127.0.0.1:3845";
  };
in
{
  inherit zone lanAddress backends;
  hosts = builtins.listToAttrs (
    map (name: {
      name = "${name}.${zone}";
      value = lanAddress;
    }) (builtins.attrNames backends)
  );
}
