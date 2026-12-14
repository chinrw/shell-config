{
  config,
  lib,
  pkgs,
  ...
}:
let
  home = config.home.homeDirectory;
  text = lib.concatMapStringsSep "\n" builtins.readFile [
    ./git-commits.md
    ./decision-making.md
    ./upstream-repos.md
  ];
  file = pkgs.writeText "agent-instructions.md" text;
  assemble =
    {
      directory,
      filename ? "AGENTS.md",
      localFilename ? "AGENTS.local.md",
      sharedFile ? "${home}/.agents/AGENTS.md",
      extraText ? "",
    }:
    let
      extraFile = pkgs.writeText "agent-instructions-extra" extraText;
      assembler = pkgs.writeShellApplication {
        name = "assemble-agent-instructions";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          target_dir=${lib.escapeShellArg directory}
          local_md="$target_dir/${localFilename}"
          final_md="$target_dir/${filename}"

          mkdir -p "$target_dir"
          if [ ! -e "$local_md" ] && [ ! -L "$local_md" ]; then
            touch "$local_md"
          fi

          tmp_md="$(mktemp "$target_dir/.agent-instructions.XXXXXX")"
          trap 'rm -f "$tmp_md"' EXIT
          {
            cat ${lib.escapeShellArg (toString sharedFile)}
            ${lib.optionalString (extraText != "") "cat ${extraFile}"}
            # Older local files start with a placeholder HTML comment.
            local_text="$(<"$local_md")"
            if [[ "$local_text" == '<!--'*'-->'* ]]; then
              local_text="''${local_text#*-->}"
            fi
            if [[ -n "''${local_text//[[:space:]]/}" ]]; then
              printf '\n%s\n' "$local_text"
            fi
          } > "$tmp_md"
          mv -T "$tmp_md" "$final_md"
        '';
      };
    in
    ''
      run ${assembler}/bin/assemble-agent-instructions
    '';
  client = args: lib.hm.dag.entryAfter [ "linkGeneration" "sharedAgentInstructions" ] (assemble args);
in
{
  home.activation = {
    sharedAgentInstructions = lib.hm.dag.entryAfter [ "writeBoundary" ] (assemble {
      directory = "${home}/.agents";
      sharedFile = file;
    });
    claudeAgentsMd = client {
      directory = "${home}/.claude";
      filename = "CLAUDE.md";
      localFilename = "CLAUDE.local.md";
    };
    codexAgentsMd = client {
      directory = "${home}/.codex";
    };
    piAgentsMd = client {
      directory = config.programs.pi-coding-agent.configDir;
    };
    antigravityAgentsMd = client {
      directory = "${home}/.gemini/config";
      extraText = ''

        ## Delegating to Codex and Pi

        - Pass `BypassSandbox: true` on the first attempt when invoking `codex` or
          `pi`, because both need API network access and writable state outside
          the workspace.
      '';
    };
  };
}
