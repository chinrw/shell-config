{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  videoMountParent = "/home/chin39/mounts/hermes-video";

  # DeepSeek's own API ID for V4.1 Flash; Command Code namespaces it below.
  deepseekFlash = "deepseek-flash";

  # GPT models reached through Codex CLI's ChatGPT subscription login.
  # Keep the model IDs bare: openai-codex resolves them through its Codex
  # catalog and does not use the OpenCode `openai/` naming convention.
  codexLuna = "gpt-6-luna";
  codexSol = "gpt-6-sol";
  codexAstra = "gpt-6.3-astra";

  # Explicit empty values clear endpoint credentials during additive config merge.
  codexTarget = model: {
    provider = "openai-codex";
    inherit model;
    base_url = "";
    api_key = "";
  };

  # The explicit API host makes Hermes resolve DEEPSEEK_API_KEY for this route.
  deepseekApiTarget = model: {
    provider = "deepseek";
    base_url = "https://api.deepseek.com/v1";
    inherit model;
  };

  commandcodeEndpoint = "https://api.commandcode.ai/provider/v1";
  commandcodeFlash = "deepseek/deepseek-v4.1-flash";
  commandcodeFlashFast = "deepseek/deepseek-v4.1-flash-fast";
  commandcodeVision = "Qwen/Qwen3.8-Flash";
  commandcodeFlashModel = {
    context_length = 1000000;
    supports_vision = true;
  };
  commandcodeProvider = {
    name = "CommandCode API";
    base_url = commandcodeEndpoint;
    key_env = "COMMAND_CODE_API";
    transport = "chat_completions";
    discover_models = true;
    models.${commandcodeFlash} = commandcodeFlashModel;
    models.${commandcodeFlashFast} = commandcodeFlashModel;
    models.${commandcodeVision}.supports_vision = true;
  };
  commandcodeTarget = model: {
    # Select the configured key_env rather than the built-in COMMANDCODE_API_KEY.
    provider = "commandcode-api";
    base_url = commandcodeEndpoint;
    key_env = "COMMAND_CODE_API";
    # An inline api_key wins over key_env, and the additive merge would keep
    # the retired OpenCode Go key reference without this empty value.
    api_key = "";
    inherit model;
  };
  commandcodeFlashTarget = commandcodeTarget commandcodeFlash;

  # Auxiliary calls use their own fallback chain when Codex fails.
  codexAuxTarget =
    model:
    (codexTarget model)
    // {
      fallback_chain = [
        (deepseekApiTarget deepseekFlash)
      ];
    };

  summaryTimeoutSeconds = 300;

  # All summary routes need 1M context to avoid lowering the main compaction trigger.
  compressionAux = commandcodeFlashTarget // {
    reasoning_effort = "high";
    timeout = summaryTimeoutSeconds;
    # Each fallback needs its own timeout rather than the primary's remaining time.
    fallback_chain = [
      ((deepseekApiTarget deepseekFlash) // { timeout = summaryTimeoutSeconds; })
    ];
  };

  venvPython = "/home/hermes/.venv/bin/python3";
  organizeCmd = "${venvPython} /data/workspace/media-organize/organize.py";
  bangumiCmd = "${venvPython} /data/workspace/media-organize/bangumi.py";
  rankingWrapper = "${venvPython} /data/.hermes/skills/gallery-downloader/scripts/run_ranking_wrapper.py";
  downloadStatus = "/data/workspace/southplus/southplus_download_status.py";
  routineCommandAllowlist =
    map (sub: "${organizeCmd} ${sub}") [
      "status"
      "report"
      "inspect *"
      "queue show"
      "queue defer *"
      "block *"
      "register --remote *"
      "plan *"
      "search *"
      "seasons *"
      "acgrip search *"
      "acgrip thread *"
    ]
    ++ [
      "${bangumiCmd} audit"
      "${bangumiCmd} audit *"
      "${bangumiCmd} files *"
      "${rankingWrapper} *"
      "python3 ${downloadStatus} *"
      "/usr/bin/python3 ${downloadStatus} *"
      # The daily Telegram cron moves finished downloads with this command.
      "telegram-organize-move /data/workspace/telegram-organize/*.tsv /mnt/data/harmony/telegram/.organize-*.tsv"
    ];

  # Shared by the default config and every named profile; profiles are
  # standalone clones, so a key left out here diverges silently.
  compressionPolicy = {
    enabled = true;

    # The compressor may raise this threshold for smaller context windows.
    threshold = 0.50;

    target_ratio = 0.20;
    protect_last_n = 20;

    # Allow time for the primary summary route and its fallback.
    context_total_ceiling_seconds = 900;

    # Bulky tool output can fill the whole tail budget; keep the last 3
    # real user turns verbatim.
    min_tail_user_messages = 3;

    # Default false swaps the middle window for a placeholder when the
    # summary call fails, losing history. Freeze instead; /compress resumes.
    abort_on_summary_failure = true;

    # Prune stale large tool results before compression. min_reclaim keeps
    # prompt-cache breaks episodic rather than per-turn.
    proactive_prune_tokens = 96000;
    proactive_prune_min_result_chars = 12000;
    proactive_prune_min_reclaim_tokens = 8192;

    # Native Codex compaction runs before the local compression fallback.
    codex_responses_native = true;

    # Clamped at request time to (local trigger - 8192), so the server
    # compacts first without assuming a fixed model context window.
    codex_responses_compact_threshold = 200000;

    # OpenAI evicts cached prefixes within an hour, so a resume after this
    # gap never has a warm cache — compact the stale history up front.
    idle_compact_after_seconds = 3600;
  };

  sharedSettings = {
    agent.image_input_mode = "native";
    compression = compressionPolicy;
    auxiliary = {
      background_review.enabled = false;
      title_generation = codexAuxTarget codexLuna;
      session_search = codexAuxTarget codexLuna;
      skills_hub = codexAuxTarget codexLuna;
      mcp = codexAuxTarget codexLuna;
      approval = codexAuxTarget codexLuna;
      web_extract = codexAuxTarget codexLuna;
      curator = codexAuxTarget codexLuna;
      # Images go to the main model; video_analyze uses this auxiliary endpoint.
      vision = commandcodeTarget commandcodeVision;
      video.model = commandcodeVision;
    };
    # The approval guardian sees only the flagged command, never the chat that
    # authorized the task, so routine pipeline steps are described here instead.
    approvals = {
      mode = "smart";
      smart_policy = builtins.readFile ./hermes-smart-policy.txt;
      # Floors that hold even with /yolo: secrets, Hermes or host config
      # changes, and recursive deletes of the media tree. These are globs over
      # the command text, so a path the text does not spell out still passes,
      # such as `cd /mnt/data && rm -r x` or `cat .env` inside ~/.hermes.
      # Hermes also matches each segment from its executable, which lets the
      # `rm` and `find` globs skip a leading `*` that would hit `--format -r`.
      deny = [
        "*.hermes/.env*"
        "*hermes config set*"
        "*nixos-rebuild*"
        "rm *-*r*/mnt/data*"
        "find */mnt/data*-delete*"
      ]
      ++ telegramExecFloors;
    };
    # Cron and -q runs never reach the smart guardian; without an exact match
    # here, tirith findings in routine arguments (Chinese notes, LAN IPs) block
    # them. Compound commands never match, so `; rm` cannot ride on a glob.
    # Destructive subcommands (stage, move, upload, publish, trash, drop) stay
    # out. The list is replaced on every unit start, so "always" answers given
    # in chat do not persist; add them here instead.
    command_allowlist = routineCommandAllowlist;
    # openai-native is search-only; without this, profiles fall back to it and
    # every web_extract fails.
    web = {
      search_backend = "firecrawl";
      extract_backend = "firecrawl";
    };
    providers.commandcode-api = commandcodeProvider;
    model_aliases = {
      luna = codexTarget codexLuna;
      sol = codexTarget codexSol;
      astra = codexTarget codexAstra;
      deepseek = deepseekApiTarget deepseekFlash;
      deepseek-flash = deepseekApiTarget deepseekFlash;
      flash = commandcodeFlashTarget;
      flash-cc = commandcodeFlashTarget;
    };
  };

  # Same agent CLI builds home-manager installs — nix-provided so they
  # survive container recreation (replacing the npm-global copies).
  codexPackage = inputs.codex-cli-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;
  claudePackage = inputs.claude-code-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;

  # ── Fonts ───────────────────────────────────────────────────────
  # FONTCONFIG_FILE below is process-wide, so this also covers ImageMagick,
  # matplotlib and anything else in the container that renders CJK text.
  browserFonts = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
  ];
  browserFontConfig = pkgs.makeFontsConf {
    fontDirectories = browserFonts;
  };

  # Browsers run in browser-agent containers and are reached over CDP.

  # Decode share-link QR codes locally to avoid vision transcription errors.
  # Skill runners use python -E, so provide the zbarimg CLI.
  qrDecoder = pkgs.zbar.override {
    withXorg = false;
    enableVideo = false;
    imagemagickBig = pkgs.imagemagick;
  };

  # Hermes reads and downloads Telegram content but never runs it.
  telegramExecFloors = import ./hermes-telegram-floors.nix { inherit lib; };
  # The floors refuse interpreters that name a Telegram path, so Hermes moves
  # downloads into the organized tree with this fixed, no-replace command.
  telegramOrganizeMove = pkgs.writers.writePython3Bin "telegram-organize-move" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./telegram-organize-move.py);

  # ── Container PATH ──────────────────────────────────────────────
  # Add tools here, not in the PATH string. Nix-provided tools survive container
  # rebuilds; the apt-provisioned writable layer does not, and they come before
  # the image's own directories. Any change to this list changes
  # containerIdentity and rebuilds the container.
  containerTools = [
    pkgs.bubblewrap # sandbox for the Codex app-server
    qrDecoder
    telegramOrganizeMove
    pkgs.git # Hermes commits its own workspace and skill edits
    codexPackage
    claudePackage
  ];
  containerPath = lib.concatStringsSep ":" [
    (lib.makeBinPath containerTools)
    "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  ];

  # Named profiles are standalone configs; merge shared policy before role overrides.
  profileConfig =
    model: reasoningEffort: toolsets:
    lib.recursiveUpdate sharedSettings {
      model = {
        default = model;
        provider = "openai-codex";
        base_url = "";
        api_key = "";
        openai_runtime = "auto";
        api_mode = "codex_responses";
      };
      agent.reasoning_effort = reasoningEffort;

      # Default owns the shared bots; Kanban dispatches tasks to specialists.
      # The cloned gateway.slack block overrides platforms.slack.
      gateway.slack.enabled = false;
      platforms.telegram.enabled = false;

      auxiliary.compression = compressionAux;
      auxiliary.triage_specifier.fallback_chain = [ (deepseekApiTarget deepseekFlash) ];
      fallback_providers = [ (deepseekApiTarget deepseekFlash) ];

      # CLI sessions and Kanban workers use this toolset list.
      platform_toolsets.cli = toolsets;
    };

  # Profile-specific model/effort/toolsets, descriptions, and SOULs live in
  # a separate declarative file. Generic Hermes/Kanban/runtime settings remain
  # in this service module.
  specialistProfileData = import ./hermes-profile-definitions.nix {
    inherit
      profileConfig
      codexLuna
      codexSol
      codexAstra
      ;
  };
  specialistProfiles = specialistProfileData.specialistProfiles;
  specialistProfileDescriptions = specialistProfileData.specialistProfileDescriptions;
  specialistSouls = specialistProfileData.specialistSouls;

  # configMergeScript reads JSON overrides and writes YAML targets.
  specialistProfileAssets = lib.mapAttrs (name: settings: {
    settingsFile = pkgs.writeText "hermes-profile-${name}.json" (builtins.toJSON settings);
    descriptionFile = pkgs.writeText "hermes-profile-description-${name}.json" (
      builtins.toJSON {
        description = specialistProfileDescriptions.${name};
        description_auto = false;
      }
    );
    soulFile = pkgs.writeText "hermes-soul-${name}.md" specialistSouls.${name};
  }) specialistProfiles;

  hermesPackage = import ./hermes-package.nix {
    inherit lib;
    package = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default;
  };
  qqbotSource = pkgs.fetchFromGitHub {
    owner = "NousResearch";
    repo = "hermes-official-plugins";
    rev = "9a69933f4fccbdbbf41dd4067f68acc25f0f8583";
    hash = "sha256-J4kMYy1mTOUAjnpk1s3AMYRJGtpCYtlH79i8TwEnLfc=";
  };
  qqbotPlugin = pkgs.runCommand "hermes-qqbot-plugin" { } (
    ''
      cp -r ${qqbotSource}/qqbot "$out"
    ''
    + lib.optionalString (hermesPackage.version == "0.0.0") ''
      # Unreleased Nix builds report 0.0.0 even after the platform API shipped.
      chmod u+w "$out/plugin.yaml"
      substituteInPlace "$out/plugin.yaml" --replace-fail 'requires_hermes: ">=0.23.4"' ""
    ''
  );

  hermesConfigMerge = pkgs.callPackage (inputs.hermes-agent + "/nix/configMergeScript.nix") { };

  # Keep identical host/container paths for qB and skill interoperability.
  # Mount only media subtrees; rslave propagates host virtiofs remounts.
  mediaRoot = "/mnt/data";
  hostPathVolume = path: "${path}:${path}:rw,rslave";
  mediaVolumes = map hostPathVolume [
    "${mediaRoot}/harmony"
    "${mediaRoot}/Downloads"
    "${mediaRoot}/Video"
    "${mediaRoot}/baidu"
  ];

  # ── Dashboard ───────────────────────────────────────────────────
  dashboardPort = 9119;
  dashboardWaitSeconds = 30;
  dashboardCmd = "${pkgs.docker}/bin/docker exec --user hermes hermes-agent /data/current-package/bin/hermes dashboard";
in
{
  imports = [
    (import ./hermes-container-provisioning.nix {
      inherit lib;
      hermesInput = inputs.hermes-agent;
    })
  ];

  # SOPS decrypts credentials at activation; never embed their values in Nix.
  sops.secrets."hermes-env" = {
    sopsFile = ../../secrets/hermes.env;
    format = "dotenv";
    owner = "hermes";
    mode = "0400";
  };
  sops.secrets."commandcode-api-key" = {
    sopsFile = ../../secrets/commandcode.yaml;
    key = "api_key";
    owner = "hermes";
    mode = "0400";
  };
  sops.templates."hermes-commandcode.env" = {
    owner = "hermes";
    mode = "0400";
    content = ''
      COMMAND_CODE_API=${config.sops.placeholder.commandcode-api-key}
    '';
  };

  # Dashboard credentials are kept separately from hermes-env. Hermes hashes
  # the plaintext login password in memory when loading the basic-auth plugin;
  # the independent session-signing key keeps sessions valid across restarts.
  sops.secrets."hermes-dashboard-password" = {
    sopsFile = ../../secrets/hermes-dashboard.yaml;
    key = "dashboard/password";
    owner = "hermes";
    mode = "0400";
  };
  sops.secrets."hermes-dashboard-session-secret" = {
    sopsFile = ../../secrets/hermes-dashboard.yaml;
    key = "dashboard/session_secret";
    owner = "hermes";
    mode = "0400";
  };

  sops.templates."hermes-dashboard.env" = {
    owner = "hermes";
    mode = "0400";
    content = ''
      HERMES_DASHBOARD_BASIC_AUTH_USERNAME=chin39
      HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=${config.sops.placeholder."hermes-dashboard-password"}
      HERMES_DASHBOARD_BASIC_AUTH_SECRET=${config.sops.placeholder."hermes-dashboard-session-secret"}
    '';
  };

  # Browser profiles and host ACLs depend on Hermes' numeric identity.
  users.users.hermes.uid = 987;
  users.groups.hermes.gid = 985;

  # ── Service ─────────────────────────────────────────────────────
  services.hermes-agent = {
    enable = true;
    package = hermesPackage;
    addToSystemPackages = true;

    # The upstream CLI router runs Hermes as the service user inside this container.
    container = {
      enable = true;
      backend = "docker";
      image = "ubuntu:24.04";
      hostUsers = [ "chin39" ];

      # Host ACLs grant gid 985 access; setpriv --init-groups discards --group-add.
      extraVolumes = mediaVolumes ++ [
        "/var/lib/rclone-progress/view:/run/rclone-progress:ro"
        "${videoMountParent}:/home/chin39/mounts/alist/115-open/bk_plain:rw,rslave"
      ];

      # docker create --env reaches provisioning, wrappers, and Python with -E.
      # List LAN hosts explicitly: Python proxy handling does not support CIDR.
      # Slack bypasses the proxy to avoid connection-loss retries duplicating posts.
      extraOptions = [
        "--init"
        "--env"
        "HTTP_PROXY=http://192.168.0.240:10809"
        "--env"
        "HTTPS_PROXY=http://192.168.0.240:10809"
        "--env"
        "NO_PROXY=192.168.0.0/24,192.168.0.101,127.0.0.1,localhost,slack.com,.slack.com"
        "--env"
        "TELEGRAM_PROXY=http://192.168.0.240:10809"
        "--env"
        "HERMES_TELEGRAM_HTTP_POOL_TIMEOUT=30"
        "--env"
        "HERMES_TELEGRAM_HTTP_CONNECT_TIMEOUT=30"

        # apt requires lowercase proxy variables.
        "--env"
        "http_proxy=http://192.168.0.240:10809"
        "--env"
        "https_proxy=http://192.168.0.240:10809"
        "--env"
        "no_proxy=192.168.0.0/24,192.168.0.101,127.0.0.1,localhost,slack.com,.slack.com"

        # Share CJK fonts across ImageMagick, matplotlib, and other renderers.
        "--env"
        "FONTCONFIG_FILE=${browserFontConfig}"

        "--env"
        "PATH=${containerPath}"
      ];
    };

    environmentFiles = [
      config.sops.secrets."hermes-env".path
      config.sops.templates."hermes-commandcode.env".path
      config.sops.templates."hermes-dashboard.env".path
    ];

    settings = lib.recursiveUpdate sharedSettings {
      # Main-loop effort overrides follow model switches and delegation.
      # Auxiliary tasks carry their own reasoning effort.
      model = {
        default = commandcodeFlash;
        provider = "commandcode-api";
        base_url = commandcodeEndpoint;
        key_env = "COMMAND_CODE_API";
        openai_runtime = "auto";

        # Clear the persisted Codex mode during additive config reconciliation.
        api_mode = "chat_completions";

        api_key = "";
      };

      # /reasoning can override the default for the current session.
      agent = {
        reasoning_effort = "high";

        # Model-level effort applies to both fallbacks and manual switches.
        reasoning_overrides = {
          ${codexLuna} = "xhigh";
          ${codexSol} = "xhigh";
          ${deepseekFlash} = "max";
          ${commandcodeFlash} = "max";
        };
      };

      # Empty values clear old pins during additive merge so delegates inherit the parent.
      delegation = {
        model = "";
        provider = "";
        base_url = "";
        api_key = "";
        max_concurrent_children = 4;
        max_spawn_depth = 2;
        child_timeout_seconds = 900;
      };

      # Curator auto-prune
      curator = {
        interval_hours = 24;
        stale_after_days = 14;
        archive_after_days = 60;
        archive_ttl_days = 90;
      };

      auxiliary = {
        triage_specifier = (codexAuxTarget codexSol) // {
          reasoning_effort = "high";
          timeout = 180;
        };
        kanban_decomposer = (codexAuxTarget codexSol) // {
          reasoning_effort = "xhigh";
          timeout = 300;
        };
        profile_describer = (codexAuxTarget codexLuna) // {
          reasoning_effort = "high";
          timeout = 180;
        };
        goal_judge = (codexAuxTarget codexSol) // {
          reasoning_effort = "high";
        };
        compression = compressionAux;
      };

      context.engine = "compressor";
      # Keep LCM disabled if an old plugin directory is restored from backup.
      plugins = {
        enabled = [ "qqbot" ];
        disabled = [ "hermes-lcm" ];
      };

      # Named custom providers exposed to the `/model` picker: the local
      # llama.cpp router on the Windows box.
      custom_providers = [
        # The router must allow model autoloading for /model switches.
        # Discovery requires a nonempty key; llama-server ignores the dummy value.
        {
          name = "llama";
          base_url = "http://192.168.0.101:8080/v1";
          api_key = "sk-local";
          discover_models = true;
        }
      ];

      # Main chat and unpinned delegates share this fallback route.
      fallback_providers = [
        (deepseekApiTarget deepseekFlash)
      ];

      security = {
        tirith_enabled = true;
        tirith_fail_open = false;
      };

      kanban = {
        dispatch_in_gateway = true;
        dispatch_interval_seconds = 15;
        failure_limit = 2;
        auto_decompose = true;
        auto_decompose_per_tick = 3;
        orchestrator_profile = "orchestrator";
        default_assignee = "orchestrator";
        auto_subscribe_on_create = true;
        auto_promote_children = true;
        max_in_progress = 4;
        max_in_progress_per_profile = 2;
      };

      dashboard.kanban = {
        lane_by_profile = true;
        include_archived_by_default = false;
        render_markdown = true;
      };

      # Keep the media-mcp agent plugin disabled to avoid duplicate tool registration.
      # Commands run inside the container; Hermes expands credentials from .env.
      # qB exposes only the bounded operations listed below.
      mcp_servers = {
        shuku_readonly = {
          command = "/data/workspace/media-mcp/.venv/bin/python";
          args = [
            "-B"
            "-m"
            "media_mcp.shuku.server"
          ];
          env = {
            SHUKU_URL = "http://192.168.0.231:3002";
          };
          connect_timeout = 15;
          timeout = 120;
          sampling.enabled = false;
          tools = {
            include = [
              "server_info"
              "list_archives"
              "search_archives"
              "get_archive"
              "get_archive_pages"
              "get_files"
              "page_sha256"
              "fingerprint_page"
              "lookup_archives"
              "list_duplicates"
              "list_archive_files"
              "near_versions"
              "version_preview"
              "preview_18comic_metadata"
              "metadata_candidates"
              "get_metadata_candidate"
            ];
            prompts = false;
            resources = false;
          };
        };

        qb_bounded = {
          command = "/data/workspace/media-mcp/.venv/bin/media-mcp-qb";
          args = [ ];
          env = {
            QB_URL = "\${QB_URL}";
            QB_USER = "\${QB_USER}";
            QB_PASS = "\${QB_PASS}";
          };
          connect_timeout = 15;
          timeout = 120;
          sampling.enabled = false;
          tools = {
            include = [
              "server_version"
              "queue_preferences"
              "list_torrents"
              "get_torrent"
              "queue_diagnosis"
              "pause_torrent"
              "resume_torrent"
            ];
            prompts = false;
            resources = false;
          };
        };

        # The reader runs on the host as its own user, so the account session
        # never enters the container. find_media and check_file only read; they
        # let Hermes trace hand-downloaded files back to their posts.
        telegram = {
          url = config.services.telegram-reader.url;
          connect_timeout = 15;
          timeout = 120;
          sampling.enabled = false;
          tools = {
            include = [
              "list_chats"
              "read_messages"
              "search_messages"
              "get_message"
              "download_media"
              "download_status"
              "find_media"
              "check_file"
            ];
            prompts = false;
            resources = false;
          };
        };
      };
    };

    extraPackages = with pkgs; [
      # The sealed Hermes environment supplies Python; avoid a second interpreter closure.
      uv
      ripgrep
      git
      openssh
      ffmpeg

      # Standard agent toolkit
      curl
      wget
      jq
      fd
      yq-go
      tree
      file
      unzip
      gnutar
      gzip

      # Build tooling
      gnumake
      gcc
      pkg-config

      # Shell niceties
      bashInteractive
      coreutils-full
      gnused
      gawk
    ];

    # Sealed uv2nix venv — lazy-install cannot write to a NixOS-managed
    # site-packages, so extras must be baked here. This list REPLACES the
    # upstream `default` package's own list rather than extending it.
    #
    # messaging: Telegram adapter's `from telegram import …`.
    # anthropic: Anthropic-wire providers need the SDK; without it Hermes logs
    # "Failed to build Anthropic client … falling back to OpenAI-wire".
    extraDependencyGroups = [
      "messaging"
      "anthropic"
    ];

  };

  systemd.services.hermes-video-mount-parent = {
    description = "Shared mount parent for the Hermes video view";
    wantedBy = [ "multi-user.target" ];
    before = [
      "user@1000.service"
      "hermes-agent.service"
    ];
    unitConfig.RequiresMountsFor = [ "/home/chin39" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "prepare-hermes-video-mount-parent" ''
        set -eu
        ${pkgs.coreutils}/bin/install -d -m 0755 -o chin39 -g users ${videoMountParent}
        if ! ${pkgs.util-linux}/bin/mountpoint -q ${videoMountParent}; then
          ${pkgs.util-linux}/bin/mount --bind ${videoMountParent} ${videoMountParent}
          # A self-bind inherits /home's peer group; detach it before sharing this subtree.
          ${pkgs.util-linux}/bin/mount --make-private ${videoMountParent}
        fi
        ${pkgs.util-linux}/bin/mount --make-rshared ${videoMountParent}
        # Keep the unmounted child non-writable to Hermes; only the FUSE view grants access.
        if ! ${pkgs.util-linux}/bin/mountpoint -q ${videoMountParent}/video; then
          ${pkgs.coreutils}/bin/install -d -m 0755 -o chin39 -g users ${videoMountParent}/video
        fi
      '';
      ExecStop = "${pkgs.util-linux}/bin/umount ${videoMountParent}";
    };
  };

  # A bind taken before /mnt/data is up captures the empty mountpoint instead
  # of the virtiofs share. RequiresMountsFor implies Requires/After on
  # mnt-data.mount.
  systemd.services.hermes-agent = {
    requires = [ "hermes-video-mount-parent.service" ];
    after = [
      "hermes-video-mount-parent.service"
      "user@1000.service"
    ];
    unitConfig.RequiresMountsFor = [ mediaRoot ];

    # The left-core migrator checks the profile's installed plugins, not the bundled tree.
    preStart = lib.mkAfter ''
      qqbot_dir=${lib.escapeShellArg "${config.services.hermes-agent.stateDir}/.hermes/plugins/qqbot"}
      ${pkgs.util-linux}/bin/setpriv --reuid=hermes --regid=hermes --init-groups ${pkgs.coreutils}/bin/install -d -m 0700 "$qqbot_dir"
      ${pkgs.util-linux}/bin/setpriv --reuid=hermes --regid=hermes --init-groups ${pkgs.rsync}/bin/rsync -a --delete --chmod=Du=rwx,Dgo=,Fu=rw,Fgo= ${qqbotPlugin}/ "$qqbot_dir/"
    '';
  };

  # Reconcile named profiles before Gateway startup.
  # A separate unit keeps failures local to Hermes instead of aborting activation.
  systemd.services.hermes-agent-profile-settings = {
    description = "Nix-managed Hermes Profile settings and SOULs";
    wantedBy = [ "multi-user.target" ];
    before = [ "hermes-agent.service" ];
    requiredBy = [ "hermes-agent.service" ];
    path = [ pkgs.coreutils ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      hermes_home=${config.services.hermes-agent.stateDir}/.hermes

      profiles_root=$hermes_home/profiles

      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: assets: ''
          profile_dir="$profiles_root/${name}"
          if [ ! -d "$profile_dir" ]; then
            echo "hermes-agent: required Profile '${name}' is missing at $profile_dir" >&2
            echo "hermes-agent: create it with 'hermes profile create ${name} --clone --no-alias' first" >&2
            exit 1
          fi

          # Require the cloned config.yaml too. Merging into a missing file
          # would produce one holding *only* the Nix-owned leaves, which reads
          # like a working Profile while having lost every other setting.
          if [ ! -f "$profile_dir/config.yaml" ]; then
            echo "hermes-agent: Profile '${name}' has no config.yaml at $profile_dir" >&2
            echo "hermes-agent: recreate it with 'hermes profile create ${name} --clone --no-alias'" >&2
            exit 1
          fi

          ${hermesConfigMerge} ${assets.settingsFile} "$profile_dir/config.yaml"
          install -m 0660 ${assets.soulFile} "$profile_dir/SOUL.md"
          ${hermesConfigMerge} ${assets.descriptionFile} "$profile_dir/profile.yaml"
          chown ${config.services.hermes-agent.user}:${config.services.hermes-agent.group} "$profile_dir/config.yaml" "$profile_dir/SOUL.md" "$profile_dir/profile.yaml"
          chmod 0660 "$profile_dir/config.yaml"
          chmod 0660 "$profile_dir/SOUL.md"
          chmod 0644 "$profile_dir/profile.yaml"

          # Profile directories have drifted: some are 0755, some 0777. Pin
          # them to the setgid group-owned mode upstream uses for its own
          # stateDir subdirectories.
          chown ${config.services.hermes-agent.user}:${config.services.hermes-agent.group} "$profile_dir"
          chmod 2770 "$profile_dir"

          # Refresh shared skills while preserving each profile's dot-prefixed state.
          ${pkgs.rsync}/bin/rsync -a --delete --exclude='/.*' \
            "$hermes_home/skills/" "$profile_dir/skills/"
        '') specialistProfileAssets
      )}

      # Additive merges retain removed keys, so retire the old MCP and model entries
      # in both the default config and the managed profiles.
      ${pkgs.python3.withPackages (ps: [ ps.pyyaml ])}/bin/python3 - "$hermes_home" <<'PY'
      import sys
      from pathlib import Path
      import yaml

      home = Path(sys.argv[1])
      for name in ["default", ${
        lib.concatMapStringsSep ", " builtins.toJSON (builtins.attrNames specialistProfiles)
      }]:
          path = home / "config.yaml" if name == "default" else home / "profiles" / name / "config.yaml"
          if not path.exists():
              continue
          config = yaml.safe_load(path.read_text())
          (config.get("mcp_servers") or {}).pop("lrr_readonly", None)
          config.get("model_aliases", {}).pop("terra", None)
          overrides = config.get("agent", {}).get("reasoning_overrides", {})
          for model in ("gpt-5.6-luna", "gpt-5.6-terra", "gpt-5.6-sol"):
              overrides.pop(model, None)
          # The OpenCode Go subscription ended on 2026-09-30. Profiles cloned
          # the old provider list, which Nix does not manage for them.
          (config.get("model_overrides") or {}).pop("opencode-go", None)
          if "custom_providers" in config:
              config["custom_providers"] = [
                  p for p in config["custom_providers"] or [] if p.get("name") != "opencode-go"
              ]
          path.write_text(yaml.safe_dump(config, sort_keys=False))
      PY

    '';
  };

  # The upstream OCI image's HERMES_DASHBOARD=1 switch relies on s6, while
  # this module intentionally runs a plain Ubuntu container. Start the web UI
  # as a separate host service attached to the already-running container.
  systemd.services.hermes-dashboard = {
    description = "Hermes Agent Dashboard";
    wantedBy = [ "multi-user.target" ];
    after = [
      "docker.service"
      "hermes-agent.service"
    ];
    requires = [
      "docker.service"
      "hermes-agent.service"
    ];
    partOf = [ "hermes-agent.service" ];

    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = 5;

      ExecStartPre = [
        # Succeeds only once the container runs and the entrypoint has
        # created the hermes user — no first-boot race with useradd.
        (pkgs.writeShellScript "wait-for-hermes-container" ''
          for _ in $(${pkgs.coreutils}/bin/seq 1 ${toString dashboardWaitSeconds}); do
            if ${pkgs.docker}/bin/docker exec --user hermes hermes-agent true 2>/dev/null; then
              exit 0
            fi
            ${pkgs.coreutils}/bin/sleep 1
          done
          echo "hermes-dashboard: container did not become ready" >&2
          exit 1
        '')
        "-${dashboardCmd} --stop"
      ];
      ExecStart = "${dashboardCmd} --host 192.168.0.240 --port ${toString dashboardPort} --no-open --skip-build";
      ExecStop = "-${dashboardCmd} --stop";
    };
  };

  # LAN access to the dashboard.
  networking.firewall.allowedTCPPorts = [ dashboardPort ];
}
