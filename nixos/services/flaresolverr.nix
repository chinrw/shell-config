{ ... }:
{
  services.flaresolverr = {
    enable = true;
    # The API is unauthenticated, so any LAN host can submit fetches.
    openFirewall = true;
  };

  # Chromium ignores these and takes its proxy from each request's `proxy`
  # field. They cover what FlareSolverr's Python layer fetches itself.
  systemd.services.flaresolverr.environment = {
    LOG_LEVEL = "info";
    LOG_HTML = "false";
    CAPTCHA_SOLVER = "none";
    TZ = "Asia/Shanghai";
    http_proxy = "http://192.168.0.240:10809";
    https_proxy = "http://192.168.0.240:10809";
    no_proxy = "127.0.0.1,localhost,192.168.0.0/24";
    HTTP_PROXY = "http://192.168.0.240:10809";
    HTTPS_PROXY = "http://192.168.0.240:10809";
    NO_PROXY = "127.0.0.1,localhost,192.168.0.0/24";
  };
}
