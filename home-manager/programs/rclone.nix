{
  config,
  lib,
  pkgs,
  hostname,
  progressEnabled ? false,
  downloaderEnabled ? false,
  ...
}:

let
  # vm-nix only provides the FUSE 3 setuid wrapper.
  fusermount =
    if hostname == "vm-nix" then "/run/wrappers/bin/fusermount3" else "/run/wrappers/bin/fusermount";
  progressDir = "/mnt/data/.rclone-progress/native";
  nativeLogFlags = lib.optionalString progressEnabled (
    "--use-json-log --stats 10s "
    + "--log-file=${progressDir}/\${INVOCATION_ID}.jsonl "
    + "--log-file-max-size 16M --log-file-max-backups 4 "
  );
  progressStart = pkgs.writeShellScript "rclone-progress-start" ''
    set -eu
    umask 027
    ${pkgs.coreutils}/bin/mkdir -p -m 2750 ${lib.escapeShellArg progressDir}
    prefix="${progressDir}/$INVOCATION_ID"
    # install strips the inherited reader ACL, while a default ACL overrides umask.
    (set -C; : > "$prefix.jsonl")
    ${pkgs.coreutils}/bin/chmod 0640 "$prefix.jsonl"
    printf '{"schema":"rclone_execution_v1","invocation_id":"%s","boot_id":"%s","at":%s}\n' \
      "$INVOCATION_ID" "$(${pkgs.coreutils}/bin/cat /proc/sys/kernel/random/boot_id)" \
      "$(${pkgs.coreutils}/bin/date +%s)" > "$prefix.started.tmp"
    ${pkgs.coreutils}/bin/chmod 0640 "$prefix.started.tmp"
    ${pkgs.coreutils}/bin/mv "$prefix.started.tmp" "$prefix.started.json"
  '';
  progressStop = pkgs.writeShellScript "rclone-progress-stop" ''
    set -eu
    umask 027
    prefix="${progressDir}/$INVOCATION_ID"
    printf '{"schema":"rclone_execution_v1","invocation_id":"%s","result":"%s","code":"%s","status":"%s","at":%s}\n' \
      "$INVOCATION_ID" "''${SERVICE_RESULT:-unknown}" "''${EXIT_CODE:-unknown}" \
      "''${EXIT_STATUS:-unknown}" "$(${pkgs.coreutils}/bin/date +%s)" > "$prefix.finished.tmp"
    ${pkgs.coreutils}/bin/chmod 0640 "$prefix.finished.tmp"
    ${pkgs.coreutils}/bin/mv "$prefix.finished.tmp" "$prefix.finished.json"
  '';
  rcloneService =
    {
      name,
      REMOTE_NAME,
      REMOTE_PATH ? "/",
      MOUNT_DIR ? "%h/mounts/${name}",
      POST_MOUNT_SCRIPT ? ''""'',
      RCLONE_RC_ON ? "false",
      RCLONE_TEMP_DIR ? "/tmp/rclone/%u/${name}",
      RCLONE_TPSLIMIT ? "0",
      RCLONE_TPSLIMIT_BURST ? "1",
      RCLONE_BWLIMIT ? "0",
      RCLONE_MOUNT_DAEMON_TIMEOUT ? "0",
      RCLONE_MOUNT_MULTI_THREAD_STREAMS ? "4",
      RCLONE_MOUNT_TIMEOUT ? "10m",
      RCLONE_MOUNT_TRANSFER ? "4",
      RCLONE_MOUNT_DIR_CACHE_TIME ? "5m",
      RCLONE_MOUNT_MAX_READ_AHEAD ? "256k",
      RCLONE_MOUNT_POLL_INTERVAL ? "1m0s",
      RCLONE_MOUNT_ATTR_TIMEOUT ? "15s",
      RCLONE_MOUNT_UMASK ? "022",
      RCLONE_MOUNT_VFS_CACHE_MAX_AGE ? "1h0m0s",
      RCLONE_MOUNT_VFS_CACHE_MAX_SIZE ? "128G",
      RCLONE_MOUNT_VFS_CACHE_MODE ? "writes",
      RCLONE_MOUNT_VFS_CACHE_POLL_INTERVAL ? "1m30s",
      RCLONE_MOUNT_VFS_READ_CHUNK_SIZE ? "128M",
      RCLONE_MOUNT_VFS_READ_CHUNK_SIZE_LIMIT ? "off",
      RCLONE_MOUNT_VFS_WRITE_BACK ? "1m",
      RCLONE_MOUNT_VFS_WRITE_WAIT ? "30s",
    }:
    {
      "rclone-${name}" = {
        Unit = {
          Description = "RClone mount of users remote %i using filesystem permissions";
          Documentation = "http://rclone.org/docs/";
          After = "network-online.target";
        };
        Install = {
          WantedBy = [ "default.target" ];
        };

        Service = {
          Type = "notify";
          TimeoutSec = "900";
          ExecStartPre = [
            # Drop any stale mount left by an unclean stop. A leftover blocks
            # every remount ("directory already mounted"). "-" ignores the
            # error when there is nothing to clean.
            "-${fusermount} -zu ${MOUNT_DIR}"
            # rclone does not create the mount point, and a new host has none.
            "${pkgs.coreutils}/bin/mkdir -p ${MOUNT_DIR}"
          ];
          ExecStart = ''
            ${pkgs.rclone}/bin/rclone mount \
                        --config=${config.xdg.configHome}/rclone/rclone.conf \
                        --allow-other \
                        --default-permissions \
                        --rc=${RCLONE_RC_ON} \
                        --cache-tmp-upload-path=${RCLONE_TEMP_DIR}/upload \
                        --cache-chunk-path=${RCLONE_TEMP_DIR}/chunks \
                        --cache-workers=8 \
                        --transfers=${RCLONE_MOUNT_TRANSFER} \
                        --cache-writes \
                        --cache-dir=${RCLONE_TEMP_DIR}/vfs \
                        --cache-db-path=${RCLONE_TEMP_DIR}/db \
                        --tpslimit=${RCLONE_TPSLIMIT} \
                        --tpslimit-burst=${RCLONE_TPSLIMIT_BURST} \
                        --multi-thread-streams=${RCLONE_MOUNT_MULTI_THREAD_STREAMS} \
                        --no-modtime \
                        --drive-use-trash \
                        --stats=0 \
                        --checkers=16 \
                        --bwlimit=${RCLONE_BWLIMIT} \
                        --cache-info-age=60m \
                        --attr-timeout=${RCLONE_MOUNT_ATTR_TIMEOUT} \
                        --timeout=${RCLONE_MOUNT_TIMEOUT} \
                        --daemon-timeout=${RCLONE_MOUNT_DAEMON_TIMEOUT} \
                        --dir-cache-time=${RCLONE_MOUNT_DIR_CACHE_TIME} \
                        --dir-perms=0777 \
                        --file-perms=0666 \
                        --uid=%U \
                        --gid=%G \
                        --max-read-ahead=${RCLONE_MOUNT_MAX_READ_AHEAD} \
                        --poll-interval=${RCLONE_MOUNT_POLL_INTERVAL} \
                        --umask=${RCLONE_MOUNT_UMASK} \
                        --vfs-write-back=${RCLONE_MOUNT_VFS_WRITE_BACK} \
                        --vfs-write-wait=${RCLONE_MOUNT_VFS_WRITE_WAIT} \
                        --vfs-cache-max-age=${RCLONE_MOUNT_VFS_CACHE_MAX_AGE} \
                        --vfs-cache-max-size=${RCLONE_MOUNT_VFS_CACHE_MAX_SIZE} \
                        --vfs-cache-mode=${RCLONE_MOUNT_VFS_CACHE_MODE} \
                        --vfs-cache-poll-interval=${RCLONE_MOUNT_VFS_CACHE_POLL_INTERVAL} \
                        --vfs-read-chunk-size=${RCLONE_MOUNT_VFS_READ_CHUNK_SIZE} \
                        --vfs-read-chunk-size-limit=${RCLONE_MOUNT_VFS_READ_CHUNK_SIZE_LIMIT} \
                        --log-file=/tmp/rclone-${name}.log --log-level NOTICE \
                        --write-back-cache \
                        ${REMOTE_NAME}:${REMOTE_PATH} ${MOUNT_DIR}
          '';
          ExecStartPost = "${pkgs.bash}/bin/bash -c ${POST_MOUNT_SCRIPT}";
          # Setuid wrapper, not the store binary: unmounting FUSE as non-root
          # is otherwise "Operation not permitted".
          ExecStop = "${fusermount} -zu ${MOUNT_DIR}";
          Environment = [ "PATH=/run/wrappers/bin/:$PATH" ];
          Restart = "always";
          RestartSec = "10s";
        };
      };
    };
in
{
  # Keep rg, fd, and fff out of FUSE mounts under $HOME when invoked from ~.
  home.file.".ignore".text = "mounts/\n";

  systemd.user.services = lib.attrsets.mergeAttrsList [
    (rcloneService {
      name = "alist";
      REMOTE_NAME = "alist";
      REMOTE_PATH = "/";
      RCLONE_TEMP_DIR = "${config.xdg.cacheHome}/rclone";
      RCLONE_MOUNT_DAEMON_TIMEOUT = "1h";
      RCLONE_MOUNT_MULTI_THREAD_STREAMS = "0";
      RCLONE_MOUNT_TRANSFER = "4";
      RCLONE_MOUNT_VFS_CACHE_MODE = "full";
      RCLONE_MOUNT_VFS_CACHE_MAX_AGE = "48h0m0s";
    })
    # (rcloneService {
    #   name = "union-115";
    #   REMOTE_NAME = "union-115";
    #   REMOTE_PATH = "/";
    #   RCLONE_TEMP_DIR = "${config.xdg.cacheHome}/rclone";
    #   RCLONE_MOUNT_DAEMON_TIMEOUT = "1h";
    #   RCLONE_MOUNT_MULTI_THREAD_STREAMS = "0";
    #   RCLONE_MOUNT_TRANSFER = "6";
    #   RCLONE_MOUNT_VFS_CACHE_MODE = "full";
    #   RCLONE_MOUNT_TIMEOUT = "120m";
    #   RCLONE_MOUNT_VFS_CACHE_MAX_AGE = "48h0m0s";
    # })
    # (rcloneService {
    #   name = "115-single";
    #   REMOTE_NAME = "encrypted-115-single";
    #   REMOTE_PATH = "/";
    #   RCLONE_TEMP_DIR = "${config.xdg.cacheHome}/rclone";
    #   RCLONE_MOUNT_DAEMON_TIMEOUT = "1h";
    #   RCLONE_MOUNT_MULTI_THREAD_STREAMS = "0";
    #   RCLONE_MOUNT_TRANSFER = "4";
    #   RCLONE_MOUNT_VFS_CACHE_MODE = "full";
    #   RCLONE_MOUNT_TIMEOUT = "120m";
    #   RCLONE_MOUNT_VFS_CACHE_MAX_AGE = "48h0m0s";
    # })
    # The Baidu downloader runs on one host only, or two hosts would race
    # to move the same files out of /apps/Alist.
    (lib.optionalAttrs downloaderEnabled {
      # "rclone_onedrive_sync" = {
      #   Unit = {
      #     Description = "rclone onedrive sync";
      #   };
      #   Service = {
      #     Type = "simple";
      #     ExecStart = ''
      #       ${pkgs.rclone}/bin/rclone sync \
      #                   onedrive-365: \
      #                   /mnt/data/Documents/onedrive \
      #                   --log-systemd \
      #                   --stats-one-line \
      #                   --log-level INFO \
      #                   --transfers 8 \
      #                   --multi-thread-streams 0 \
      #                   --timeout 0 \
      #                   --bwlimit 5M
      #     '';
      #   };
      # };
      "rclone_downloader" = {
        Unit = {
          Description = "rclone baidu netdisk";
        };
        Service = {
          Type = "simple";
          ExecStartPre = lib.optionals progressEnabled [ "-${progressStart}" ];
          ExecStopPost = lib.optionals progressEnabled [ "-${progressStop}" ];
          ExecStart = ''
            ${pkgs.rclone}/bin/rclone move \
                        alist:baidu/apps/Alist/ \
                        /mnt/data/baidu \
                        ${lib.optionalString (!progressEnabled) "--log-systemd"} \
                        ${nativeLogFlags}--stats-one-line \
                        --log-level INFO \
                        --transfers 8 \
                        --multi-thread-streams 0 \
                        --timeout 0 \
                        --multi-thread-chunk-size 32M \
                        --delete-empty-src-dirs \
                        --bwlimit 35M
          '';
        };
      };
      "rclone_downloader_restart" = {
        Unit = {
          Description = "Restart rclone_downloader service";
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl --user restart rclone_downloader.service";
        };
      };
    })
  ];

  systemd.user.timers = lib.optionalAttrs downloaderEnabled {
    "rclone_downloader" = {
      Unit = {
        Description = "Timer for rclone baidu netdisk";
      };
      Timer = {
        # First run 5 min after user session starts, then every 10 min
        OnStartupSec = "5min";
        OnUnitActiveSec = "10min";

        Persistent = true; # catch up on missed runs after suspend/offline
        AccuracySec = "1min";
      };
      Install = {
        WantedBy = [ "timers.target" ];
      };
    };

    # "rclone_onedrive_sync" = {
    #   Unit = {
    #     Description = "Timer for rclone onedrive sync";
    #   };
    #   Timer = {
    #     # First run 5 min after user session starts, then every 10 min
    #     OnStartupSec = "5min";
    #     OnUnitActiveSec = "10min";
    #
    #     Persistent = true; # catch up on missed runs after suspend/offline
    #     AccuracySec = "1min";
    #   };
    #   Install = {
    #     WantedBy = [ "timers.target" ];
    #   };
    # };

    "rclone_downloader_restart" = {
      Unit = {
        Description = "Timer to restart rclone_downloader service every 2 hours";
      };
      Timer = {
        OnCalendar = "00/8:00:00";
        Persistent = true;
        AccuracySec = "1min";
      };
      Install = {
        WantedBy = [ "timers.target" ];
      };
    };

  };
}
