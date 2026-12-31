# Codex writes config.toml at runtime, so declared preferences must be merged
# into a writable file rather than linked from the Nix store.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  codexPackage = inputs.codex-cli-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;
  codexZshCompletion = pkgs.runCommand "codex-zsh-completion" { } ''
    export HOME="$TMPDIR"
    mkdir -p "$HOME/.local/bin" "$out/share/zsh/site-functions"
    ${codexPackage}/bin/codex completion zsh > "$out/share/zsh/site-functions/_codex"
  '';
  renameHook = pkgs.writeShellApplication {
    name = "codex-rename-first-turn";
    runtimeInputs = [
      pkgs.git
      (pkgs.python3.withPackages (ps: [ ps.psutil ]))
      codexPackage
    ];
    text = ''
      exec python3 ${./rename-first-turn.py}
    '';
  };
  renameCommand = {
    type = "command";
    # Keep dependency upgrades out of the trust hash, but require review when
    # the naming script changes. Codex hashes the command, not its target.
    command =
      "CODEX_RENAME_SCRIPT_SHA256=${builtins.hashFile "sha256" ./rename-first-turn.py} "
      + lib.escapeShellArg "${config.home.homeDirectory}/.codex/bin/codex-rename-first-turn";
    timeout = 10;
  };
in
{
  home.packages = [
    codexZshCompletion
  ];

  programs.codex = {
    enable = true;
    package = codexPackage;
    mutableSettings = true;
    settings = {
      model_context_window = 1000000;
      model_auto_compact_token_limit = 700000;
      personality = "none";
      approvals_reviewer = "auto_review";
      check_for_update_on_startup = false;
      agents.max_concurrent_threads_per_session = 16;
      features.memories = true;
      plugins."superpowers@openai-curated".enabled = false;
      plugins."figma@openai-curated-remote".enabled = false;
      plugins."sites@openai-curated-remote".enabled = false;
      plugins."work-pets@openai-curated-remote".enabled = false;
      tui = {
        collapse_turn_details = true;
        status_line = [
          "model-with-reasoning"
          "current-dir"
          "git-branch"
          "run-state"
          "context-used"
          "five-hour-limit"
          "task-progress"
          "weekly-limit"
        ];
        keymap = {
          global = {
            open_external_editor = "ctrl-x ctrl-e";
            open_transcript = "ctrl-o";
            copy = "alt-c";
            toggle_fast_mode = "alt-o";
          };
        };
      };
    };
  };

  home.file.".codex/bin/codex-rename-first-turn".source = "${renameHook}/bin/codex-rename-first-turn";

  home.file.".codex/hooks.json".text = builtins.toJSON {
    hooks = {
      SessionStart = [
        {
          matcher = "^startup$";
          hooks = [ renameCommand ];
        }
      ];
      UserPromptSubmit = [ { hooks = [ renameCommand ]; } ];
      Stop = [
        {
          hooks = [
            (
              renameCommand
              // {
                async = true;
                timeout = 90;
              }
            )
          ];
        }
      ];
    };
  };
}
