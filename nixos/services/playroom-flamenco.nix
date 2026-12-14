{
  config,
  lib,
  pkgs,
  ...
}:
let
  account = config.users.users.chin39;
  root = "/mnt/data/Documents/PlayRoom";
  state = "${root}/.playroom/flamenco";
  runtime = "${root}/.playroom/runtime/bin";
  manager = "playroom-flamenco-manager.service";
  worker = "playroom-flamenco-cpu.service";

  # The user manager survives logout. A second manager would share its SQLite
  # database and a second worker would consume the same worker identity.
  checkLegacyUnits = pkgs.writeShellScript "playroom-flamenco-check-user-units" ''
    export XDG_RUNTIME_DIR=/run/user/${toString account.uid}
    for unit in ${manager} ${worker}; do
      if [[ -L "${account.home}/.config/systemd/user/default.target.wants/$unit" ]]; then
        echo "User unit $unit is still enabled. Skipping system startup." >&2
        exit 1
      fi
      if [[ -S "$XDG_RUNTIME_DIR/bus" ]]; then
        status=$(${pkgs.systemd}/bin/systemctl --user is-active "$unit" || true)
        case "$status" in
          inactive|failed) ;;
          *) echo "Could not confirm $unit is stopped in the user manager." >&2; exit 1 ;;
        esac
      fi
    done
  '';

  service =
    role: command:
    let
      dir = "${state}/${role}";
      home = "${dir}/home";
    in
    {
      wantedBy = [ "multi-user.target" ];
      # A deployment during a render must not interrupt the active batch.
      restartIfChanged = false;
      unitConfig = {
        RequiresMountsFor = [
          root
          account.home
        ];
        ConditionPathIsMountPoint = "/mnt/data";
      };
      path = [
        pkgs.bash
        pkgs.coreutils
      ];
      environment = {
        HOME = home;
        XDG_CONFIG_HOME = "${home}/.config";
        XDG_DATA_HOME = "${home}/.local/share";
      };
      serviceConfig = {
        User = account.name;
        Group = account.group;
        Type = "simple";
        WorkingDirectory = dir;
        ExecCondition = checkLegacyUnits;
        ExecStart = "${root}/infra/run.sh ${command}";
        UnsetEnvironment = [
          "DISPLAY"
          "WAYLAND_DISPLAY"
        ];
        UMask = "0077";
        Restart = "on-failure";
        RestartSec = 12;
        TimeoutStopSec = 30;
        NoNewPrivileges = true;
      };
    };
in
{
  # Flamenco looks for the PlayRoom job compiler next to its real executable.
  systemd.services.playroom-flamenco-manager =
    lib.recursiveUpdate (service "manager" "${state}/manager/flamenco-manager")
      {
        description = "PlayRoom private Flamenco Manager";
        after = [ "network.target" ];
        environment.BROWSER = "${pkgs.coreutils}/bin/false";
      };

  systemd.services.playroom-flamenco-cpu =
    lib.recursiveUpdate (service "cpu" "${runtime}/flamenco-worker")
      {
        description = "PlayRoom loopback Flamenco CPU Worker";
        after = [ manager ];
        requires = [ manager ];
        environment.PLAYROOM_CPU_WORKER = "1";
        serviceConfig = {
          Nice = 5;
          KillMode = "control-group";
        };
      };
}
