{
  config,
  lib,
  pkgs,
  ...
}:
let
  runners = {
    rex = {
      enable = true;
      name = "rex-nixos-ci";
      url = "https://github.com/rex-rs/rex";
      cacheDir = "/cache/rex-runner";
      labels = [ "nixos-ci-canary" ];
    };
    asterinas-selfhost = {
      enable = true;
      name = "asterinas-selfhost-nixos-ci";
      url = "https://github.com/chinrw/asterinas";
      cacheDir = "/cache/asterinas-selfhost-runner";
      labels = [
        "asterinas-selfhost"
        "nix"
      ];
      # Its jobs boot QEMU guests with several GiB of RAM. Under memory
      # pressure the kernel should pick this runner before the others.
      oomScoreAdjust = 500;
    };
    stocks = {
      enable = true;
      count = 6;
      name = "stocks-nixos-ci";
      url = "https://github.com/chinrw/stocks";
      # Cargo and uv lock their caches, and the e2e job consumes other jobs' tarballs.
      cacheDir = "/cache/stocks-ci";
      labels = [ "nix" ];
    };
  };
  enabledRunners = lib.filterAttrs (_: runner: runner.enable) runners;
  stocksInstances =
    if runners.stocks.count == 1 then
      [ "stocks" ]
    else
      map (i: "stocks-${toString i}") (lib.range 1 runners.stocks.count);
  runnerWorkDirs =
    lib.mapAttrs (name: _: "/work/${name}-runner") (removeAttrs enabledRunners [ "stocks" ])
    // lib.optionalAttrs (enabledRunners ? stocks) (
      lib.genAttrs stocksInstances (name: "/work/github-runner-${name}")
    );
in
{
  imports = [ ../services/github-runner-private-token.nix ];

  systemd.tmpfiles.rules =
    map (workDir: "d ${workDir} 0700 ci ci -") (lib.attrValues runnerWorkDirs)
    ++ lib.mapAttrsToList (_: runner: "d ${runner.cacheDir} 0700 ci ci -") (
      removeAttrs enabledRunners [ "stocks" ]
    )
    ++ lib.optionals (enabledRunners ? stocks) [
      "d /cache/stocks-ci/cargo 0700 ci ci -"
      "d /cache/stocks-ci/uv 0700 ci ci -"
      "d /cache/stocks-ci/xdg 0700 ci ci -"
      "d /cache/stocks-ci/share 0700 ci ci 3d"
      "d /cache/stocks-ci/target 0700 ci ci -"
    ];

  services.github-runners = lib.mapAttrs (name: runner: {
    inherit (runner) enable name url;
    count = runner.count or 1;
    user = "ci";
    group = "ci";
    tokenFile = "/var/lib/ci-secrets/${name}-registration-token";
    tokenType = "registration";
    replace = true;
    nodeRuntimes = [ "node24" ];
    # Each replica needs its own directory under /work, not a shared checkout.
    workDir = if name == "stocks" then "/work/%N" else "/work/${name}-runner";
    extraLabels = runner.labels ++ [
      "nixos"
      "docker"
      "kvm"
      "trusted"
    ];
    extraPackages = with pkgs; [
      curl
      docker
      python3
      qemu
    ];
    extraEnvironment = {
      http_proxy = config.networking.proxy.default;
      https_proxy = config.networking.proxy.default;
      no_proxy = config.networking.proxy.noProxy;
      NO_PROXY = config.networking.proxy.noProxy;
      XDG_CACHE_HOME = runner.cacheDir;
      CARGO_BUILD_JOBS = "4";
    }
    // lib.optionalAttrs (name == "stocks") {
      CARGO_HOME = "/var/cache/stocks-ci/cargo";
      UV_CACHE_DIR = "/var/cache/stocks-ci/uv";
      XDG_CACHE_HOME = "/var/cache/stocks-ci/xdg";
      UV_LINK_MODE = "copy";
    };
    serviceOverrides = {
      Restart = lib.mkForce "on-failure";
      RestartSec = "30s";
      BindPaths = [ "/dev/kvm" ];
      DeviceAllow = [ "/dev/kvm rw" ];
      ReadWritePaths = [ runner.cacheDir ];
      InaccessiblePaths = lib.optional (name != "stocks") "-/cache/stocks-ci";
      OOMScoreAdjust = runner.oomScoreAdjust or 0;
      PrivateUsers = false;
      # Workflow container jobs read /proc/1/cgroup before creating the job network.
      ProtectProc = "default";
      RestrictNamespaces = "user mnt pid ipc net";
      SystemCallFilter = [
        "@system-service"
        "unshare"
        "setns"
        "clone"
        "clone3"
        "pkey_alloc"
        "pkey_free"
        "pkey_mprotect"
        "mount"
        "umount2"
        "pivot_root"
      ];
    };
  }) runners;

  systemd.services =
    (lib.mapAttrs' (
      name: _:
      lib.nameValuePair "github-runner-${name}" {
        wants = [ "docker.service" ];
        after = [ "docker.service" ];
        unitConfig.RequiresMountsFor = [
          "/cache"
          "/work"
        ];
      }
    ) runnerWorkDirs)
    // {

      # An updater run can rebuild hundreds of packages, so it only starts on an
      # idle machine. Jobs that arrive mid-run proceed anyway, because a runner
      # that waits for the updater can stall CI for hours.
      shell-config-updater.serviceConfig.ExecCondition = pkgs.writeShellScript "skip-updater-while-ci-busy" ''
        if ${pkgs.procps}/bin/pgrep -u ci -f '(^|/)\.?Runner\.Worker(-wrapped)?([[:space:]]|$)' >/dev/null; then
          exit 1
        fi
      '';
    };
}
