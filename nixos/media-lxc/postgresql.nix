{ pkgs, ... }:
{
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_17;
    dataDir = "/var/lib/postgresql/17";
  };

  services.postgresqlBackup = {
    enable = true;
    # /var/backup is 0700 owned by kikoeru-neo, so keep PostgreSQL dumps under /var/lib.
    location = "/var/lib/postgresql-backups";
    backupAll = true;
    compression = "zstd";
    # Triggered directly before restic-backups-media-lxc so scheduled and manual
    # backup runs always capture a fresh dump without racing a separate timer.
    startAt = [ ];
  };

  systemd.services.postgresqlBackup = {
    restartIfChanged = false;
    onFailure = [ "email-failure@%n.service" ];
  };
}
