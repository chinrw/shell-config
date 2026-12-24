{
  config,
  hostname,
  lib,
  pkgs,
  username,
  ...
}:
let
  backup = config.services.restic.backups.${hostname};
  backupUnit = "restic-backups-${hostname}";
  home = config.users.users.${username}.home;
in
{
  imports = [ (import ../../lib/failure-email.nix).nixos ];

  sops.secrets.restic_password = {
    sopsFile = ../../secrets/restic-password;
    format = "binary";
    owner = username;
    group = "users";
    mode = "0400";
  };

  services.restic.backups.${hostname} = {
    initialize = false;
    repository = "/mnt/data/backup/restic";
    passwordFile = config.sops.secrets.restic_password.path;
    user = username;

    paths = [
      "${home}/Documents"
      "${home}/.*"
    ];

    exclude = [
      ".cache"
      ".direnv"
      ".venv"
      ".ws-cargo-home"
      "__pycache__"
      "node_modules"
      "target"
      "test/initramfs/build"
      # A lost machine key is replaced and re-keyed with the admin key, so a
      # copy in the backup only widens who can decrypt the secrets.
      "${home}/.config/sops/age"
      "${home}/.antigravity-hub-server"
      "${home}/.cargo/git"
      "${home}/.cargo/registry"
      "${home}/.codex/cache"
      "${home}/.codex/packages"
      "${home}/.codex/worktrees"
      "${home}/.conda/envs"
      "${home}/.conda/pkgs"
      "${home}/.gemini/antigravity/worktrees"
      "${home}/.local/share/docker"
      "${home}/.local/share/nvim"
      "${home}/.local/share/pnpm/store"
      "${home}/.local/share/uv/python"
      "${home}/.local/share/zed"
      "${home}/.m2/repository"
      "${home}/.npm"
      "${home}/.pi/agent/ayu/checkpoints"
      "${home}/.pi/agent/npm"
      "${home}/.rustup"
      "${home}/.zed_server"
    ];

    extraBackupArgs = [
      "--host=${hostname}"
      "--group-by=host"
      "--retry-lock=30m"
      "--one-file-system"
      "--exclude-caches"
      "--tag"
      hostname
      "--tag"
      "daily"
      "-v"
    ];

    # Force the progress meter on under systemd (restic suppresses it
    # when stdout is not a TTY). 0.2 = one update every 5 seconds —
    # enough to confirm liveness without flooding the journal.
    progressFps = 0.2;

    backupPrepareCommand = ''
      set -euo pipefail
      ${pkgs.coreutils}/bin/ls /mnt/data >/dev/null
      ${pkgs.util-linux}/bin/mountpoint -q /mnt/data
      ${lib.getExe backup.package} unlock
    '';

    timerConfig = {
      OnCalendar = lib.mkDefault "*-*-* 03:00:00";
      Persistent = true;
      AccuracySec = "1min";
    };

    checkOpts = [
      "--retry-lock=30m"
      "--read-data-subset=10%%"
      "-v"
    ];
  };

  systemd.services.${backupUnit} = {
    onFailure = [ "email-failure@%n.service" ];
    unitConfig = {
      RequiresMountsFor = [ "/mnt/data" ];
      StartLimitIntervalSec = "12h";
      StartLimitBurst = 3;
    };
    environment = {
      # Larger packs reduce the number of uploads through OpenList's 115 backend.
      RESTIC_PACK_SIZE = "64";
      RESTIC_COMPRESSION = "max";
    };
    serviceConfig = {
      Group = "users";
      # Exit 3 still saves a snapshot, although some source files were unreadable.
      SuccessExitStatus = "3";
      Restart = "on-failure";
      RestartSec = "30min";
      # Notify only after the retry limit is exhausted.
      RestartMode = "direct";
    };
  };
}
