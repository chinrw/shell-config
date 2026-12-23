{ ... }:
{
  imports = [ ../services/restic.nix ];

  services.restic.backups.media-lxc = {
    paths = [ "/var/lib" ];

    exclude = [
      "/var/lib/docker"
      "/var/lib/jellyfin/cache"
      "/var/lib/jellyfin/config-jellyfin/log"
      "/var/lib/kikoeru-neo/cache"
      "/var/lib/lastlog"
      "/var/lib/logrotate.status"
      # Live PostgreSQL cluster files are replaced by logical dumps in /var/lib/postgresql-backups.
      "/var/lib/postgresql/17"
      "/var/lib/postgresql-backups/*.in-progress.sql*"
      "/var/lib/postgresql-backups/*.prev.sql*"
      "/var/lib/private/AdGuardHome/data/querylog*"
      "/var/lib/shuku/*/cache"
      "/var/lib/suwayomi-server/.local/share/Tachidesk/bin"
      "/var/lib/suwayomi-server/.local/share/Tachidesk/logs"
      "/var/lib/systemd"
    ];

    timerConfig.OnCalendar = "*-*-* 02:30:00";
  };

  systemd.services.restic-backups-media-lxc = {
    wants = [ "postgresqlBackup.service" ];
    after = [ "postgresqlBackup.service" ];
    serviceConfig = {
      # Read service-owned directories under /var/lib while writing the idmapped
      # /mnt/data/backup/restic repository as chin39:users.
      AmbientCapabilities = [ "CAP_DAC_READ_SEARCH" ];
      CapabilityBoundingSet = [ "CAP_DAC_READ_SEARCH" ];
    };
  };
}
