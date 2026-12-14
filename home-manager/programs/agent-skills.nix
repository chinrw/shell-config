{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  mattSkillsIn =
    category:
    let
      root = "${inputs.mattpocock-skills}/skills/${category}";
    in
    lib.mapAttrs (name: _: "${root}/${name}") (
      lib.filterAttrs (
        name: type: type == "directory" && builtins.pathExists "${root}/${name}/SKILL.md"
      ) (builtins.readDir root)
    );
  mattSkills = lib.attrsets.unionOfDisjoint (mattSkillsIn "engineering") (
    mattSkillsIn "productivity"
  );

  # The PR template conflicts with repo rules; setup is a one-off bootstrap.
  # Keep them available in Claude without making them resident in every agent.
  sources =
    lib.attrsets.unionOfDisjoint
      (removeAttrs mattSkills [
        "pr"
        "setup-matt-pocock-skills"
      ])
      {
        agent-browser = "${./agent-skills/agent-browser}";
        aihot = "${inputs.khazix-skills}/aihot";
        humanizer = inputs.humanizer;
        neat-freak = "${inputs.khazix-skills}/neat-freak";
        stop-that-shit = "${inputs.stop-that-shit}/skills/stop-that-shit";
      }
    // {
      research = "${./agent-skills/research}";
    };

  explicitOnly = [
    "stop-that-shit"
    "humanizer"
    "code-review"
    "grilling"
    "wizard"
    "neat-freak"
    "tdd"
  ];

  # Codex reads openai.yaml; the other clients use SKILL.md frontmatter.
  configureSkill =
    name: source:
    if lib.elem name explicitOnly || name == "diagnosing-bugs" then
      pkgs.runCommand "skill-${name}" { } (
        ''
          cp -R ${source}/. "$out"
          chmod -R u+w "$out"
          cd "$out"
        ''
        + (
          if name == "diagnosing-bugs" then
            ''
              sed -i 's/^description:.*/description: Diagnose complex bugs or performance regressions when the cause is unclear or the failure is hard to reproduce./' SKILL.md
            ''
          else
            ''
              sed -i '1a disable-model-invocation: true' SKILL.md
              mkdir -p agents
              if grep -qs 'allow_implicit_invocation:' agents/openai.yaml; then
                sed -i 's/allow_implicit_invocation: true/allow_implicit_invocation: false/' agents/openai.yaml
              else
                printf '\npolicy:\n  allow_implicit_invocation: false\n' >> agents/openai.yaml
              fi
            ''
        )
      )
    else
      source;
  sharedSkills = lib.mapAttrs configureSkill sources;

  # Codex and Pi read ~/.agents/skills directly. Claude needs its own entry
  # points, but not a separate plugin or a second copy of the catalog.
  claudeOnlySkills =
    lib.genAttrs [ "hv-analysis" "khazix-writer" "storage-analyzer" ] (
      name: "${inputs.khazix-skills}/${name}"
    )
    // lib.genAttrs [ "mtg-card-evaluation" "mtg-deck-analysis" ] (
      name: "${inputs.mtg-agent-skill}/${name}"
    );
  claudeSkills =
    removeAttrs sharedSkills [ "code-review" ]
    // claudeOnlySkills
    // {
      inherit (mattSkills) setup-matt-pocock-skills;
    };
in
{
  imports = [ inputs.agent-skills.homeManagerModules.default ];

  programs.agent-skills = {
    enable = true;
    exclude = [ "codex-delegate" ];
  };

  home.file =
    lib.mapAttrs' (
      name: source:
      lib.nameValuePair ".claude/skills/${name}" {
        inherit source;
        # Keep the layout of directories materialized by earlier generations.
        recursive =
          claudeOnlySkills ? ${name}
          || builtins.elem name [
            "aihot"
            "neat-freak"
          ];
      }
    ) claudeSkills
    // {
      # Bare /code-review belongs to Claude and /pr to ECC. Command files keep
      # the old qualified names without loading the entire plugin a second time.
      ".claude/commands/mattpocock-skills/code-review.md".source = "${sharedSkills.code-review}/SKILL.md";
      ".claude/commands/mattpocock-skills/pr.md".source = "${mattSkills.pr}/SKILL.md";
    };

  home.activation.sharedAgentSkills = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    (
      export PATH=${pkgs.coreutils}/bin:$PATH
      agents=${lib.escapeShellArg "${config.home.homeDirectory}/.agents"}
      skills="$agents/skills"
      manifest="$agents/.shell-config-managed-skills"
      run mkdir -p "$skills"

      declare -A desired=(
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            name: source: "[${lib.escapeShellArg name}]=${lib.escapeShellArg source}"
          ) sharedSkills
        )}
      )
      declare -A previous=() managed=()
      if [[ -f "$manifest" ]]; then
        while IFS=$'\t' read -r name source; do
          [[ -n "$name" ]] || continue
          if [[ -z "$source" ]]; then
            echo "agent-skills: malformed entry for $name in $manifest" >&2
            exit 1
          fi
          previous["$name"]="$source"
          if [[ -L "$skills/$name" && -z "''${desired[$name]+set}" ]]; then
            if [[ "$(readlink "$skills/$name")" != "$source" ]]; then
              echo "agent-skills: $skills/$name points elsewhere" >&2
              exit 1
            fi
            run rm "$skills/$name"
          fi
        done < "$manifest"
      fi

      for name in "''${!desired[@]}"; do
        source="''${desired[$name]}"
        target="$skills/$name"
        if [[ ! -f "$source/SKILL.md" ]]; then
          echo "agent-skills: no SKILL.md in $source" >&2
          exit 1
        fi
        if [[ -L "$target" ]]; then
          current="$(readlink "$target")"
          if [[ "$current" != "$source" ]]; then
            if [[ "$current" != "''${previous[$name]-}" ]]; then
              echo "agent-skills: $target points elsewhere" >&2
              exit 1
            fi
            run ln -sfnT "$source" "$target"
          fi
        elif [[ -e "$target" ]]; then
          continue
        else
          run ln -s "$source" "$target"
        fi
        managed["$name"]="$source"
      done

      if [[ ! -v DRY_RUN ]]; then
        tmp="$(mktemp "$manifest.XXXXXX")"
        trap 'rm -f "$tmp"' EXIT
        for name in "''${!managed[@]}"; do
          printf '%s\t%s\n' "$name" "''${managed[$name]}"
        done | sort > "$tmp"
        mv "$tmp" "$manifest"
      fi
    )
  '';

  # Both ~/.claude/skills setup and ~/.agents/.shell-config-managed-skills
  # pruning must finish before agent-skills adopts or updates links.
  home.activation.agentSkills = lib.hm.dag.entryAfter [
    "claudeCodeAssets"
    "sharedAgentSkills"
  ] (lib.mkDefault "");
}
