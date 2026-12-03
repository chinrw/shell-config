let
  zone = "home.midashood.top";
  lanAddress = "192.168.0.241";
  backends = {
    openlist = "127.0.0.1:5244";
    lrr = "127.0.0.1:3001";
    jellyfin = "127.0.0.1:8096";
    kikoeru = "127.0.0.1:8888";
    stocks = "127.0.0.1:5002";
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
