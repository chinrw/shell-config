{
  noProxy = builtins.concatStringsSep "," [
    "localhost"
    "127.0.0.1"
    "::1"
    "192.168.0.240"
    "192.168.0.241"
    "192.168.0.211"
    "10.0.0.242"
    "192.168.0.0/16"
    "10.0.0.0/8"
    "172.16.0.0/12"
    "100.64.0.0/10"
    ".localdomain"
    ".${(import ./home-web.nix).zone}"
  ];

  # Google's .cn zones would otherwise match domestic .cn rules and go direct,
  # letting Google assign ISP-local China GGC caches.
  googleCnDomains = [
    "g.cn"
    "ggpht.cn"
    "gkecnapps.cn"
    "google.cn"
    "googleapis.cn"
    "googlecnapps.cn"
    "gstatic.cn"
    "gstaticcnapps.cn"
  ];
}
