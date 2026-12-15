# A zellij or tmux server already running outside the scope stays outside;
# start a new one inside agentsh for its children to inherit the limits.
{ pkgs, ... }:
let
  jobs = "8";
  agentsh = pkgs.writeShellApplication {
    name = "agentsh";
    text = ''
      if [ $# -eq 0 ]; then
        set -- "''${SHELL:-/bin/sh}" -l
      fi
      # Nested call: a scope under the same slice adds nothing, run in place.
      if grep -q '/agents\.slice/' /proc/self/cgroup; then
        exec "$@"
      fi
      # Explicit -j arguments override these defaults.
      export MAKEFLAGS=-j${jobs}
      export CARGO_BUILD_JOBS=${jobs}
      export CMAKE_BUILD_PARALLEL_LEVEL=${jobs}
      export GOFLAGS=-p=${jobs}
      # systemd-run rewrites $VAR in the command line by default, which
      # breaks any argument carrying shell syntax.
      exec systemd-run --user --scope --quiet --expand-environment=no \
        --slice=agents.slice --unit="agentsh-$$" -- "$@"
    '';
  };
in
{
  systemd.user.slices.agents.description = "Coding agents started through agentsh";

  environment.systemPackages = [ agentsh ];
}
