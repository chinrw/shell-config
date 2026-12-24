# This is your system's configuration file.
# Use this to configure your system environment (it replaces /etc/nixos/configuration.nix)
{
  inputs,
  lib,
  outputs,
  config,
  pkgs,
  username,
  smallNode,
  localCacheSubstituters,
  localCacheTrustedKeys,
  ...
}:
{
  imports = [ inputs.sops-nix.nixosModules.sops ];

  nixpkgs = {
    # You can add overlays here
    overlays = [
      # If you want to use overlays exported from other flakes:
      # neovim-nightly-overlay.overlays.default
      outputs.overlays.llvm-pin
      outputs.overlays.additions
      outputs.overlays.modifications
      outputs.overlays.stable-packages
      outputs.overlays.master-packages

      # Or define it inline, for example:
      # (final: prev: {
      #   hi = final.hello.overrideAttrs (oldAttrs: {
      #     patches = [ ./change-hello-to-hi.patch ];
      #   });
      # })
    ];
    # Configure your nixpkgs instance
    config = {
      # Disable if you don't want unfree packages
      allowUnfree = true;
    };
  };

  nix =
    let
      flakeInputs = lib.filterAttrs (_: lib.isType "flake") inputs;
      # An invalid ID makes Nix reject the entire registry, including its nixpkgs pin.
      registryInputs = lib.filterAttrs (
        name: _: builtins.match "[a-zA-Z][a-zA-Z0-9_-]*" name != null
      ) flakeInputs;
      nixPathEntries = lib.mapAttrsToList (n: _: "${n}=flake:${n}") registryInputs;
    in
    {
      settings = {
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        auto-optimise-store = true;
        # Opinionated: disable global registry
        # flake-registry = "";
        #
        # nix.nixPath is an alias of this option. Normal priority replaces the
        # mkDefault entry from nixpkgs' misc/nixpkgs-flake.nix, so
        # nixPathEntries must map `nixpkgs` to keep `<nixpkgs>` defined.
        nix-path = nixPathEntries;

        trusted-users = [ "chin39" ];
        keep-outputs = lib.mkDefault (!smallNode);
        keep-derivations = lib.mkDefault (!smallNode);
        connect-timeout = lib.mkDefault 5;
        stalled-download-timeout = lib.mkDefault 30;
        fallback = lib.mkDefault true;
        log-lines = lib.mkDefault 25;
        http-connections = lib.mkDefault 50;
        # access-tokens = "@config.sops.secrets.path";
      }
      # Local binary caches selected per-host via `localCaches` in flake.nix and
      # resolved from lib/caches.nix. No-op unless a host opts in. This writes the
      # daemon's own /etc/nix/nix.conf, so it is honored without the trusted-user
      # dance the home-manager path needs.
      // lib.optionalAttrs (localCacheSubstituters != [ ]) {
        extra-substituters = localCacheSubstituters;
        extra-trusted-public-keys = localCacheTrustedKeys;
      };
      # Opinionated: disable channels
      channel.enable = false;

      # Opinionated: make flake registry and nix path match flake inputs.
      # `nixpkgs` is dropped from the map on purpose: nixpkgs' own
      # misc/nixpkgs-flake.nix pins the `nixpkgs` registry key to whichever
      # nixpkgs built this system, so we let it be the sole owner of that key
      # (same approach as darwin/configuration.nix). This avoids a conflicting
      # `nix.registry.nixpkgs` definition and stays correct regardless of how the
      # system's nixpkgs input is named or which channel a host builds from.
      registry = lib.mapAttrs (_: flake: { inherit flake; }) (removeAttrs registryInputs [ "nixpkgs" ]);
    };

  # nh clean all prunes both /nix/var/nix/profiles and users' XDG profiles
  # (~/.local/state/nix/profiles), which nix-collect-garbage skips.
  programs.nh = {
    enable = lib.mkDefault true;
    clean = {
      enable = lib.mkDefault true;
      dates = lib.mkDefault "03:15";
      extraArgs = lib.mkDefault "--keep 5 --keep-since 21d --keep-one";
    };
  };
  systemd.timers.nh-clean = lib.mkIf config.programs.nh.clean.enable {
    timerConfig.RandomizedDelaySec = lib.mkDefault "45min";
  };

  virtualisation.docker = {
    enable = lib.mkDefault (!smallNode);
    rootless = {
      enable = lib.mkDefault (!smallNode);
      setSocketVariable = lib.mkDefault (!smallNode);
      daemon.settings = {
        features.cdi = true;
      };
    };
    daemon.settings = {
      features.cdi = true;
    };
  };

  environment.systemPackages =
    with pkgs;
    [
      git
      curl
      tzdata
      inputs.neovim-nightly-overlay.packages.${pkgs.stdenv.hostPlatform.system}.default
    ]
    ++ lib.optionals (!smallNode) [
      (lib.hiPrio clang)
      (lib.hiPrio llvm)
      gcc
      mold
      gnumake
      rustc
      cargo
      nodejs
      pnpm_12

      wget
      wireguard-tools
      tcpdump

      bpftools
      bpftrace
      perf
      lsof
      psmisc

      btrfs-progs
      unzip
      trash-cli

      ueberzugpp
      osc # Access the system clipboard from anywhere using the ANSI OSC52 sequence
    ];
  environment.variables = {
    EDITOR = "nvim";
  };

  programs = {
    zsh.enable = true;
    nix-ld = {
      enable = !smallNode;
    };

    fuse = {
      enable = lib.mkDefault true;
      userAllowOther = lib.mkDefault true;
    };
  };

  systemd.tmpfiles.rules = [
    # M: age dirs by mtime only. / is relatime, so any /tmp traversal resets
    # dir atime and a plain age rule never fires. 21d spans a multi-day PR
    # cycle of agent scratch.
    "d /tmp 1777 root root acmM:21d"
    # cargo only flock()s this file, so its timestamps never move and the
    # cleaner would take it; the next cargo then locks a fresh inode and two
    # builds share one target dir.
    "x /tmp/*/*/.cargo-lock"
    "x /tmp/*/*/*/.cargo-lock"
  ];

  # zramSwap = {
  #   enable = true;
  # };

  time.timeZone = lib.mkDefault "Asia/Shanghai";

  users.users.${username} = {
    isNormalUser = lib.mkDefault true;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMasqR2edNuMaTk0djcs46/s/OiIQo97qa6oyF/ybgih chin39@fedora"
    ];
  };

  services.openssh = {
    enable = lib.mkDefault true;
    ports = [ 22 ];
    settings = {
      PasswordAuthentication = lib.mkDefault false;
      X11Forwarding = lib.mkDefault true;
    };
  };

  # A fuse filesystem that dynamically populates contents of /bin and /usr/bin/
  # so that it contains all executables from the PATH of the requesting
  # process. This allows executing FHS based programs on a non-FHS system. For
  # example, this is useful to execute shebangs on NixOS that assume hard coded
  # locations like /bin or /usr/bin etc.
  services.envfs.enable = lib.mkDefault true;

}
