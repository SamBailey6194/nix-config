{ config, pkgs, lib, osConfig ? { }, ... }:

# Declarative Claude Code setup, reproduced from the manual config on the
# reference machine. Applies to every device that imports it.
#
# Secrets are NOT stored in the repo. The agenix secret `claude-secrets`
# (declared per host in modules/core/secrets-*.nix, or
# hosts/devtower-intel/secrets.nix for devtower-intel; editable with
# `agenix -e secrets/claude-secrets-<host>.age`) provides, as an env file at
# /run/agenix/claude-secrets:
#     CLAUDE_MONITOR_TOKEN=...       # claude-code-monitor hook auth
#     CONTEXT7_API_KEY=...           # Context7 MCP auth
#     ELEVENLABS_API_KEY=...         # ElevenLabs MCP auth
#     TYPESAFE_API_KEY=...           # TypeSafe/Jev SDK (with-typesafe command)
# The MCP keys are read by the shared launcher (mcp-servers.nix) for Claude,
# Codex and Antigravity alike, so no client config file holds them.
# ElevenLabs' non-secret base path is declared in mcp-servers.nix instead (the
# home directory), written into each client's entry and passed to the launcher.
# settings.json itself is non-secret (the monitor token is read at hook runtime
# from that file), so it is managed declaratively here. On a new device, edit the
# agenix secret on first use; everything else is reproduced automatically.

let
  homeDir = config.home.homeDirectory;
  nodeBin = "${pkgs.nodejs_26}/bin/node";
  npmBin = "${pkgs.nodejs_26}/bin/npm";

  # mcp-mermaid renders diagrams with Playwright-driven Chromium, which is a
  # poor fit for NixOS in two ways:
  #   1. Its npm postinstall runs `playwright install --with-deps chromium`, which
  #      apt/sudo-installs system libs (no tty, no apt on NixOS) → exits 1, aborts
  #      the install, corrupts the npx cache → JSON-RPC -32000 at connect time.
  #   2. Playwright pins an exact Chromium *revision* per version; the prebuilt
  #      binary won't run on NixOS anyway, so we use nixpkgs' browsers bundle.
  # Fix: install mcp-mermaid into a fixed dir with --ignore-scripts (skips the
  # failing browser download) and pin Playwright to playwright-driver's version
  # so its expected Chromium revision matches the nixpkgs bundle. Sourcing the pin
  # from playwright-driver means `nix flake update` moves the override and the
  # browser bundle together — no manual revision chasing.
  playwrightBrowsers = "${pkgs.playwright-driver.browsers}";
  playwrightVersion = pkgs.playwright-driver.version;
  mcpMermaidVersion = "0.4.1";
  mcpMermaidDir = "${homeDir}/.claude/mcp-mermaid";
  mcpMermaidEntry = "${mcpMermaidDir}/node_modules/mcp-mermaid/build/index.js";
  mcpMermaidPkgJson = builtins.toJSON {
    name = "mcp-mermaid-pinned";
    version = "1.0.0";
    private = true;
    dependencies."mcp-mermaid" = mcpMermaidVersion;
    # Force every transitive Playwright onto the version whose Chromium revision
    # the nixpkgs browsers bundle actually ships.
    overrides = {
      playwright = playwrightVersion;
      playwright-core = playwrightVersion;
    };
  };

  # Plugins to install when missing (claudePlugins below).
  enabledPlugins = builtins.attrNames (lib.filterAttrs (_: on: on) settings.enabledPlugins);

  monitorRepo = "https://github.com/bruceyxli/claude-code-monitor.git";
  monitorDir = "${homeDir}/Repos/claude-code-monitor";
  secretsFile = "/run/agenix/claude-secrets";

  # One monitor hook entry for a given lifecycle event.
  monitorHook = event: timeout: [{
    matcher = "";
    hooks = [{
      type = "command";
      command = "${homeDir}/.claude/hooks/claude-monitor-hook ${event}";
      inherit timeout;
    }];
  }];

  # config/claude/settings-base.json is the single authority for plain Claude
  # settings (effort, workflows, UI, permissions, plugins and marketplaces).
  # Only what needs Nix belongs here: store and home paths, hooks, the status
  # line, and values tied to other modules. Change a plain setting in the JSON;
  # a key set here would silently override it (`//` is shallow).
  baseSettings = lib.importJSON ../../config/claude/settings-base.json;

  # Private mods marketplace, added here rather than in the JSON because it
  # points at a home checkout (only the sam-desktop machines have it) and needs
  # this comment. A directory source on purpose: while the mods are being
  # fine-tuned, edits to the checkout go live with /reload-plugins, with no
  # commit, push or home-manager switch.
  # After the trial, switch the source to
  #   { source = "github"; repo = "SamBailey6194/claude-code-mods"; }
  # The repo is private, so that needs a github.com git credential on the
  # machine (`gh auth setup-git`); it must not become public.
  modsCheckout = "/home/sam-desktop/Repos/personal/claude-code-mods";
  hasMods = homeDir == "/home/sam-desktop";

  # Per-tool rules for shared servers that declare `tools` (mcp-servers.nix),
  # appended to the JSON's own lists. Built from this host's inventory, so a
  # host without Blender gets no Blender rules.
  blenderMcp = import ./blender-mcp-package.nix { inherit lib osConfig; };
  toolRules = kind: lib.concatLists (lib.mapAttrsToList
    (name: server: map (tool: "mcp__${name}__${tool}") (server.tools.${kind} or [ ]))
    (import ./mcp-servers.nix { inherit pkgs lib; home = homeDir; client = "claude"; blender = blenderMcp; }));

  settings = baseSettings // {
    permissions = baseSettings.permissions // {
      allow = baseSettings.permissions.allow ++ toolRules "allow";
      ask = baseSettings.permissions.ask ++ toolRules "ask";
    };
    extraKnownMarketplaces = baseSettings.extraKnownMarketplaces
      // lib.optionalAttrs hasMods {
        claude-code-mods.source = { source = "directory"; path = modsCheckout; };
      };
    enabledPlugins = baseSettings.enabledPlugins
      // lib.optionalAttrs hasMods {
        "hello@claude-code-mods" = true;
        "session-panel@claude-code-mods" = true;
      };

    # Servers dropped from the shared inventory (mcp-removed.nix) stay off
    # even where a repository's committed .mcp.json still declares them
    # (syntek-base declares perplexity-computer): a rejection by name applies
    # in every project, without editing the repository.
    disabledMcpjsonServers = import ./mcp-removed.nix;

    # Names the style file installed below (.claude/output-styles).
    outputStyle = "Concise";

    # Hook timeouts are in seconds. hook-handler.js exits by itself after 5s,
    # or 180s for PreToolUse (remote approval), so allow just over that.
    hooks = {
      SessionStart = monitorHook "SessionStart" 5;
      SessionEnd = monitorHook "SessionEnd" 5;
      UserPromptSubmit = monitorHook "UserPromptSubmit" 5;
      PreToolUse = (monitorHook "PreToolUse" 185) ++ [{
        matcher = "Bash";
        hooks = [{
          type = "command";
          command = "${pkgs.python3}/bin/python3 ${../../scripts/nix-source-guard.py}";
          timeout = 5;
        } {
          # Deny globs in settings-base.json miss -an clusters, --no-ver
          # abbreviations and -c core.hooksPath=...; this catches those.
          type = "command";
          command = "${pkgs.python3}/bin/python3 ${../../scripts/git-no-verify-guard.py}";
          timeout = 5;
        }];
      } {
        matcher = "Write";
        hooks = [{
          type = "command";
          command = "bash ${homeDir}/.claude/hooks/block-auto-memory-write.sh";
        }];
      }];
      PostToolUse = monitorHook "PostToolUse" 5;
      Notification = monitorHook "Notification" 5;
      Stop = monitorHook "Stop" 5;
      SubagentStart = monitorHook "SubagentStart" 5;
      SubagentStop = monitorHook "SubagentStop" 5;
    };

    statusLine = {
      type = "command";
      command = "bash ${homeDir}/.claude/statusline-command.sh";
    };

    # ── Auto mode environment context ───────────────────────────────────
    #
    # `/auto-mode-setup` customises auto mode by writing an `autoMode` key
    # here, of the shape:
    #
    #   autoMode = {
    #     environment = [ "<lines describing this machine and its repos>" ];
    #     soft_deny = [ "$defaults" /* plus any tweaks */ ];
    #   };
    #
    # It CANNOT write it itself on this machine. The command states that
    # "--apply-target doesn't change where the config is written — entries
    # always land in the user settings file", and ~/.claude/settings.json is
    # a read-only symlink into /nix/store, generated from this very file.
    #
    # So use the wizard for its draft, then transcribe it here:
    #
    #   claude
    #   /auto-mode-setup --wizard posture=mixed scope=all depth=both --propose
    #
    # posture=mixed reflects this home directory holding personal
    # (SamBailey6194), syntek work, and missional-gen repos side by side.
    # The propose step writes a proposal JSON to a temp file and shows it;
    # copy its `autoMode` object into the attribute below and rebuild. Do
    # NOT run the second (`--expect-sha256 ... --apply-file ...`) phase — it
    # will fail on the read-only settings.json, and would be overwritten by
    # the next rebuild even if it succeeded.
    #
    # The scan reads CLAUDE.md files, repo facts and visibility, shell
    # history (command words only), other git repos under $HOME, and
    # transcript names. It is also the place to prune any classifier-
    # bypassing entries it flags in permissions.allow above.
    #
    # The key is `autoMode`. A proposal written on Ubuntu (claude-code 2.1.291)
    # had `environment` as a list of lines and `soft_deny` as a rule list that
    # starts with "$defaults"; other rule lists may appear — take the whole
    # object verbatim from the proposal.
    #
    # autoMode = {
    #   environment = "...";
    # };
  };
in
{
  home.packages = [
    pkgs.claude-code
    pkgs.jq # used by the statusline + block-auto-memory hooks
    # rust-analyzer-lsp runs a bare `rust-analyzer`; rustup's proxy in the
    # system profile fails until a default toolchain is set, and this per-user
    # profile comes first on PATH.
    pkgs.rust-analyzer
    # php-lsp runs a bare `intelephense --stdio`; pinned here too so the plugin
    # works on hosts without the system development module.
    pkgs.intelephense
  ];

  home.file = {
    # Declarative settings.json (no secrets — the monitor token is sourced at
    # hook runtime from the agenix env file by claude-monitor-hook).
    ".claude/settings.json".text = builtins.toJSON settings;

    ".claude/output-styles/Concise.md".text = ''
      ---
      name: Concise
      description: Clear, brief answers with the outcome first.
      keep-coding-instructions: true
      ---
      State the outcome first. Use plain language and concise paragraphs.
      Include relevant validation and limitations. Avoid repeating progress logs.
    '';

    # Global instruction + skill: use the Context7 MCP for library docs.
    ".claude/rules/context7.md".source = ../../config/claude/rules/context7.md;
    ".claude/skills/context7-mcp/SKILL.md".source = ../../config/claude/skills/context7-mcp/SKILL.md;

    ".claude/statusline-command.sh" = {
      source = ../../config/claude/statusline-command.sh;
      executable = true;
    };

    ".claude/hooks/block-auto-memory-write.sh" = {
      source = ../../config/claude/block-auto-memory-write.sh;
      executable = true;
    };

    # Monitor hook wrapper: reads only CLAUDE_MONITOR_TOKEN from the agenix
    # secret (the MCP keys in the same file stay out of the handler's
    # environment) and runs the handler. No-ops silently if the monitor repo is
    # absent, so hooks never error.
    ".claude/hooks/claude-monitor-hook" = {
      executable = true;
      text = ''
        #!/bin/sh
        HANDLER="${monitorDir}/hook-handler.js"
        [ -f "$HANDLER" ] || exit 0
        if [ -r ${secretsFile} ]; then
          CLAUDE_MONITOR_TOKEN=$(${pkgs.gnused}/bin/sed -n 's/^CLAUDE_MONITOR_TOKEN=//p' ${secretsFile})
          export CLAUDE_MONITOR_TOKEN
        fi
        exec ${nodeBin} "$HANDLER" "$1"
      '';
    };
  };

  # Clone the Claude Code Monitor repo (best-effort; the hook wrapper no-ops if
  # this hasn't run yet or fails — e.g. offline).
  home.activation.claudeCodeMonitor = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -d "${monitorDir}/.git" ]; then
      ${pkgs.git}/bin/git clone --depth 1 ${monitorRepo} "${monitorDir}" \
        || echo "warning: claude: could not clone the Claude Code Monitor into ${monitorDir} (exit $?); its hooks stay inactive" >&2
    fi
    if [ -f "${monitorDir}/package.json" ] && [ ! -d "${monitorDir}/node_modules" ]; then
      ( cd "${monitorDir}" && ${npmBin} ci --omit=dev ) \
        || echo "warning: claude: npm ci failed in ${monitorDir} (exit $?); its hooks may not run" >&2
    fi
  '';

  # Install mcp-mermaid into a fixed dir with Playwright pinned to the nixpkgs
  # browsers bundle (best-effort; needs network on first run / version bump).
  # See the playwright notes in the let block above for why this is necessary.
  home.activation.mcpMermaid = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "${mcpMermaidDir}"
    printf '%s' ${lib.escapeShellArg mcpMermaidPkgJson} > "${mcpMermaidDir}/package.json"
    want='${mcpMermaidVersion}-${playwrightVersion}'
    if [ ! -f "${mcpMermaidEntry}" ] || [ "$(cat "${mcpMermaidDir}/.pinned" 2>/dev/null)" != "$want" ]; then
      ( cd "${mcpMermaidDir}" \
        && rm -rf node_modules package-lock.json \
        && ${npmBin} install --ignore-scripts --no-audit --no-fund \
        && printf '%s' "$want" > "${mcpMermaidDir}/.pinned" ) \
        || echo "warning: mcp-mermaid: install into ${mcpMermaidDir} failed (exit $?); the MCP server will not start until a rebuild succeeds" >&2
    fi
  '';

  home.activation.claudeMcpServers = import ./mcp-activation.nix {
    inherit pkgs lib;
    home = homeDir;
    client = "claude";
    browsers = osConfig.services.browserPolicies.enable or false;
    resolve = import ./resolve-package.nix { inherit lib osConfig; };
    blender = blenderMcp;
  };

  # Browser testing goes through the brave-devtools and firefox-developer MCP
  # servers. Claude-in-Chrome is off by default (the --chrome flag can still
  # enable it), its tools are denied in settings, and no native messaging host
  # is registered, so the extension cannot reach Claude Code.
  home.activation.claudeInChromeOff = lib.hm.dag.entryAfter [ "claudeMcpServers" ] ''
    f="''${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"
    if [ -f "$f" ] && [ ! -L "$f" ] \
      && ${pkgs.jq}/bin/jq -e '.claudeInChromeDefaultEnabled != false' "$f" >/dev/null 2>&1; then
      tmp=$(mktemp "$f.XXXXXX") \
        && ${pkgs.jq}/bin/jq '.claudeInChromeDefaultEnabled = false' "$f" > "$tmp" \
        && chmod 600 "$tmp" && mv "$tmp" "$f" \
        || { rm -f "$tmp"; echo "warning: claude: could not set claudeInChromeDefaultEnabled = false in $f" >&2; }
    fi
  '';

  # Install the plugins enabled in settings-base.json when missing. Best-effort
  # (offline, or the read-only settings link: see claude-plugins.sh); each
  # failure is a warning, and Claude Code installs enabled plugins from the
  # declared marketplaces at the next session start anyway. Marketplace clones
  # use git (over SSH for GitHub sources).
  home.activation.claudePlugins = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.jq pkgs.git pkgs.openssh ]}:$PATH \
      ${pkgs.bash}/bin/bash ${./claude-plugins.sh} ${pkgs.claude-code}/bin/claude \
      ${lib.escapeShellArgs enabledPlugins} \
      || echo "warning: claude: plugin installer exited $?" >&2
  '';
}
