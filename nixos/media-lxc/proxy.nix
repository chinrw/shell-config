{
  imports = [
    ../services/adguardhome.nix
    (import ../services/xray.nix { secretName = "xray.json"; })
    (import ../services/mihomo.nix {
      lanAddress = "192.168.0.241";
      lanSocksUdp = true;
    })
  ];

  networking.proxy = {
    default = "http://127.0.0.1:10809";
    noProxy = (import ../../lib/proxy.nix).noProxy;
  };

  services.adguardhome = {
    settings.http.address = "127.0.0.1:3000";
    openFirewall = false;
    settings.dns.bind_hosts = [
      "127.0.0.1"
      "192.168.0.241"
    ];
  };
  networking.firewall.interfaces.eth0 = {
    # 10809 serves the xray HTTP proxy to LAN hosts, so their egress keeps
    # working while vm-nix, which runs the other proxy, is down.
    allowedTCPPorts = [
      53
      10808
      10809
    ];
    allowedUDPPorts = [
      53
      10808
    ];
  };

  # SillyTavern reaches the LAN proxy through its Compose bridge, not eth0.
  networking.firewall.interfaces.br-sillytavern.allowedTCPPorts = [ 10809 ];

  services.resolved.settings.Resolve.MulticastDNS = false;
  systemd.services.adguardhome = {
    wants = [ "dnscrypt-proxy.service" ];
    after = [ "dnscrypt-proxy.service" ];
  };

  services.dnscrypt-proxy.settings = {
    ignore_system_dns = true;
  };
}
