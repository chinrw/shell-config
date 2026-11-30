{ pkgs, ... }:
{
  imports = [
    ./agent-skills.nix
    ./agent-instructions
    ./antigravity.nix
    ./claude-code
    ./codex
    ./dsh.nix
    ./pi
  ];

  home.packages = [
    pkgs.abtop
  ];
}
