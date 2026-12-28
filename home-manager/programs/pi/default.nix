{
  config,
  lib,
  pkgs,
  ...
}:
let
  # The worktree provider needs the subagent core already loaded.
  approvalPackages = [
    "npm:@gotgenes/pi-subagents"
    "npm:@gotgenes/pi-subagents-worktrees"
    {
      # Only the CommandCode adapter should register the judge.
      source = "npm:pi-permission-classifier";
      extensions = [ ];
    }
    "./permission-judge.ts"
    "npm:@gotgenes/pi-permission-system"
  ];
  seedSettings = {
    theme = "tomorrow-night";
    defaultThinkingLevel = "high";
    steeringMode = "one-at-a-time";
    hideThinkingBlock = true;
    treeFilterMode = "default";
    terminal.showTerminalProgress = true;
    transport = "auto";
    quietStartup = true;
    compaction.enabled = true;
    fullscreenScrollbar = "auto";
    tuiMode = "regular";
  };
  modelSettings.providers.openai-codex.modelOverrides =
    lib.genAttrs
      [
        "gpt-5.6-luna"
        "gpt-5.6-sol"
        "gpt-5.6-terra"
        "gpt-6-astra"
        "gpt-6-luna"
        "gpt-6-sol"
        "gpt-6.1-sol"
        "gpt-6.1-terra"
      ]
      (_: {
        contextWindow = 1000000;
      });
  extensionSettings = import ./extension-settings.nix;
in
{
  programs.pi-coding-agent = {
    enable = true;
    mutableSettings = true;
    settings.packages = [
      "npm:pi-ask-user"
      "npm:pi-web-access"
      "npm:pi-add-dir"
      "npm:@plannotator/pi-extension"
      "npm:pi-slopchop"
      "npm:@narumitw/pi-usage"
      "npm:pi-btw"
      "npm:pi-interactive-shell"
      "git:github.com/davebcn87/pi-autoresearch"
      "npm:@tmustier/pi-ralph-wiggum"
      "npm:@victor-software-house/pi-curated-themes"
      "npm:pi-cc-extensions"
      "npm:@tintinweb/pi-tasks"
      "npm:@ff-labs/pi-fff"
      "npm:@ayulab/pi-rewind"
      "npm:@narumitw/pi-lsp"
      "npm:pi-zentui"
      "npm:@gamaraan/next-prompt"
      "npm:@quintinshaw/pi-dynamic-workflows"
      "npm:pi-commandcode-provider"
    ]
    ++ approvalPackages;
    extraPackages = with pkgs; [
      nodejs
      bun
      nixd
      ruff
      vtsls
    ];

    keybindings = {
      "tui.editor.cursorUp" = [
        "up"
        "ctrl+p"
      ];
      "tui.editor.cursorDown" = [
        "down"
        "ctrl+n"
      ];
      # ctrl+p stays bound to app.model.cycleForward by default; app actions
      # are matched before editor bindings, so move model cycling to alt+p.
      "app.model.cycleForward" = [ "alt+p" ];
      "tui.select.up" = [
        "up"
        "ctrl+p"
      ];
      "tui.select.down" = [
        "down"
        "ctrl+n"
      ];
      # Moved off ctrl+p/ctrl+n so they don't shadow tui.select.* in selectors.
      "app.session.togglePath" = [ "alt+shift+p" ];
      "app.session.toggleNamedFilter" = [ "alt+n" ];
      "app.models.toggleProvider" = [ "alt+shift+t" ];
    };
  };

  home.file.".pi/agent/permission-judge.ts".source = ./permission-judge.ts;

  # Existing role files are user-editable; seed only missing roles.
  home.activation.piAgentRoles = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    dest="$HOME/.pi/agent/agents"
    run mkdir -p "$dest"
    for role in ${./agents}/*.md; do
      target="$dest/''${role##*/}"
      if [[ ! -e "$target" && ! -L "$target" ]]; then
        run install -m600 "$role" "$target"
      fi
    done
  '';

  # Keep local preferences and providers, but enforce declared model limits.
  home.activation.piPreferences = lib.hm.dag.entryAfter [ "piCodingAgentMutableSettings" ] (
    lib.concatStringsSep "\n" (
      lib.mapAttrsToList
        (
          name: defaults:
          lib.hm.generators.mkImpureConfigMerger {
            inherit pkgs;
            format = "json";
            empty = "{}";
            mode = "600";
            path = "${config.programs.pi-coding-agent.configDir}/${name}";
            staticSettings = pkgs.writeText "pi-${builtins.baseNameOf name}" (builtins.toJSON defaults);
            jqOperation =
              if name == "settings.json" then
                # Home Manager preserves old entries and their positions. Retire
                # the old gates and keep the providers in dependency order.
                ''
                  $static * $dynamic
                  | ${builtins.toJSON approvalPackages} as $approval
                  | .packages |= (. - $approval + $approval)
                  | .packages |= map(select(
                      (if type == "string" then . else .source end) as $src
                      | ($src | test("^npm:(@tintinweb/pi-subagents|@czottmann/pi-automode)(@.*)?$")
                          or test("/[.]pi/managed-approval/")
                          or test("/[.]pi/approval-plugins/((subagents|worktrees)-[^/]+/node_modules/@gotgenes/pi-subagents(-worktrees)?|classifier-[^/]+/permission-judge[.]ts)$")) | not
                    ))
                ''
              else if name == "subagents-worktrees.json" then
                # Replacing the list would silently run some isolated roles in the parent checkout.
                ''
                  $dynamic
                  | .worktreeAgents |= ((. // []) as $local | $local + ($static.worktreeAgents - $local))
                ''
              else if name == "models.json" then
                "$dynamic * $static"
              else
                "$static * $dynamic";
          }
        )
        (
          extensionSettings
          // {
            "settings.json" = seedSettings;
            "models.json" = modelSettings;
          }
        )
    )
  );

  # The extension resolves the last matching rule. Use raw JSON so Nix does
  # not sort the patterns, and replace the managed policy without merging it.
  home.activation.piPermissions = lib.hm.dag.entryAfter [ "piCodingAgentMutableSettings" ] (
    lib.hm.generators.mkImpureConfigMerger {
      inherit pkgs;
      format = "json";
      empty = "{}";
      mode = "600";
      path = "${config.programs.pi-coding-agent.configDir}/extensions/pi-permission-system/config.json";
      staticSettings = ./pi-permission-system.json;
      # jaq does not auto-vivify missing parent objects on nested field assignment.
      jqOperation = ''
        $dynamic
        | ."$schema" = $static."$schema"
        | del(.yoloMode)
        | .authorizerChain = $static.authorizerChain
        | .commandEffects |= (
            (if . == null then {} else . end)
            | .git = ((.git // {}) * $static.commandEffects.git)
          )
        | .permission = $static.permission
      '';
    }
  );

  # Server catalog for @narumitw/pi-lsp. Replaces the built-in catalog
  home.file.".pi/agent/pi-lsp.json".source = ./pi-lsp.json;

  # pi-interactive-shell spawn shortcut. Default alt+shift+p collides with our
  # app.session.togglePath binding; move the extension onto a free key.
  home.file.".pi/agent/interactive-shell.json".text = builtins.toJSON {
    spawn.shortcut = "alt+i";
  };

  # Pi reserves ctrl+shift+f for fullscreen transcript search.
  home.file.".pi/agent/extensions/pi-autoresearch.json".text = builtins.toJSON {
    shortcuts.fullscreenDashboard = "ctrl+shift+y";
  };
}
