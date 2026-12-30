{ config, pkgs, lib, osConfig ? { }, ... }:

let
  # Language servers not carried by nixpkgs — see pkgs/*.nix for why.
  laravel-ls = pkgs.callPackage ../../pkgs/laravel-ls.nix { };
  django-template-lsp = pkgs.callPackage ../../pkgs/django-template-lsp.nix { };
  pytest-language-server = pkgs.callPackage ../../pkgs/pytest-language-server.nix { };
  django-language-server = pkgs.callPackage ../../pkgs/django-language-server.nix { };
  quadlet-lsp = pkgs.callPackage ../../pkgs/quadlet-lsp.nix { };

  # Zed resolves a language server by downloading its own copy unless
  # `lsp.<server>.binary` names one. Every pin below points at the same store
  # path modules/software/development.nix puts on PATH, so Zed and Neovim run
  # byte-identical servers and a fresh machine needs no network to get LSP.
  bin = path: args: { binary = { inherit path; arguments = args; }; };

  inherit (pkgs.stdenv.hostPlatform) isLinux;

  # Attribute name for servers packaged here for Linux only (pkgs/*.nix). A null
  # name drops the attribute, so on the Mac Zed falls back to its own lookup.
  linuxOnly = name: if isLinux then name else null;

  # shfmt stops reading .editorconfig as soon as it is given any formatting
  # flag, so pass the default style only when no .editorconfig sits at or above
  # the file. ~/.editorconfig (below) always does under $HOME, so the flags are
  # for files elsewhere, such as /etc. Same rule as the shfmt override in
  # home/modules/neovim.nix.
  zedShfmt = pkgs.writeShellScript "zed-shfmt" ''
    file=$1
    [[ $file == /* ]] || file=$PWD/$file
    style=(-i 2 -ci)
    dir=$file
    while [[ -n $dir ]]; do
      dir=''${dir%/*}
      if [[ -e $dir/.editorconfig ]]; then
        style=()
        break
      fi
    done
    exec ${pkgs.shfmt}/bin/shfmt "''${style[@]}" -filename "$file"
  '';

  # Kubernetes manifest globs for yaml-language-server. Keep identical to
  # k8sSchemaGlobs in home/modules/neovim.nix (see the comment there).
  k8sSchemaGlobs = [
    "k8s/**/*.{yaml,yml}"
    "kubernetes/**/*.{yaml,yml}"
    "manifests/**/*.{yaml,yml}"
    "deploy/**/*.{yaml,yml}"
    "kustomize/**/*.{yaml,yml}"
    "overlays/**/*.{yaml,yml}"
    "!templates/**"
    "!charts/**"
    "!kustomization.{yaml,yml}"
    # Kustomize patches are partial manifests (or JSON 6902 op lists), so the
    # full Kubernetes schema would flag their missing required fields.
    "!patches/**"
    "!*patch*.{yaml,yml}"
    "!Chart.yaml"
    "!values*.{yaml,yml}"
    "!*compose*.{yaml,yml}"
  ];
in
{
  # Zed editor configuration
  # Comprehensive settings for development workflow
  #
  # NOTE: We use home.file ONLY (not programs.zed-editor) because:
  # 1. The programs.zed-editor module creates its own config symlinks
  # 2. Using both causes "Read-only file system" errors during activation
  # 3. home.file gives us full control over the JSON structure
  #
  # The Zed package is installed via home.packages below.

  # Install Zed editor package
  home.packages = [ pkgs.zed-editor ];

  # Global EditorConfig defaults for everything under $HOME, read by Zed,
  # Neovim and shfmt. A project's own .editorconfig is nearer the file, so its
  # settings win; `root = true` there drops these defaults altogether.
  home.file.".editorconfig".source = ../../linters/.editorconfig;

  # Full Zed settings.json configuration
  # Using home.file with force = true to handle upgrades cleanly
  home.file.".config/zed/settings.json" = {
    force = true;  # Replace existing file/symlink
    text = builtins.toJSON {
      # Debugger
      debugger = {
        dock = "bottom";
      };

      # Theme and appearance
      theme = "Ayu Dark";
      ui_font_size = 16;
      buffer_font_family = "Ubuntu Mono";
      buffer_font_size = 16.0;

      # Editor behavior
      format_on_save = "on";
      tab_size = 2;
      show_whitespaces = "selection";
      autosave = "on_focus_change";
      vim_mode = false;

      # Terminal
      terminal = {
        shell = { program = "${pkgs.zsh}/bin/zsh"; };
        max_scroll_history_lines = 100000;
        font_size = 14.0;
        font_family = "Ubuntu Mono";
      };

      # File scanning exclusions
      file_scan_exclusions = [
        "**/.git"
        "**/node_modules"
        "**/__pycache__"
        "**/target"
        "**/.venv"
        "**/dist"
        "**/build"
      ];

      # Project panel
      project_panel = {
        button = true;
        dock = "left";
        default_width = 280;
        auto_reveal_entries = true;
        auto_fold_dirs = false;
        git_status = true;
      };

      # Git integration
      git = {
        git_gutter = "tracked_files";
        inline_blame = {
          enabled = true;
        };
      };

      # Git "Changes" panel on the RIGHT dock (project panel stays on the left),
      # grouped by folder (tree). Flip tree_view to false for a flat file list —
      # both modes are also toggleable from the panel's context menu.
      git_panel = {
        button = true;
        dock = "right";
        tree_view = true;
        default_width = 280;
      };

      # Panels
      outline_panel = {
        button = true;
        dock = "left";
      };

      collaboration_panel = {
        button = false;
      };

      notification_panel = {
        button = false;
      };

      agent = {
        button = true;
        dock = "right";
        default_width = 480;
      };

      # Tab bar
      tab_bar = {
        show = true;
        show_nav_history_buttons = true;
      };

      tabs = {
        close_position = "right";
        file_icons = true;
        git_status = true;
      };

      # Language-specific settings
      languages = {
        Python = {
          tab_size = 4;
          format_on_save = "on";
          colorize_brackets = true;
          show_edit_predictions = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = {
            external = {
              command = "ruff";
              arguments = [ "format" "-" ];
            };
          };
          language_servers = [ "pyright" "ruff" "pytest-language-server" ];
          code_actions_on_format = {
            "source.fixAll" = true;
            "source.organizeImports.ruff" = true;
          };
        };

        TypeScript = {
          format_on_save = "on";
          colorize_brackets = true;
          formatter = "prettier";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          code_actions_on_format = {
            "source.fixAll.eslint" = true;
            "source.organizeImports" = true;
          };
        };

        TSX = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
          code_actions_on_format = {
            "source.fixAll.eslint" = true;
            "source.organizeImports" = true;
          };
        };

        JavaScript = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
          code_actions_on_format = {
            "source.fixAll.eslint" = true;
          };
        };

        Markdown = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        JSON = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        JSONC = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        HTML = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        CSS = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        YAML = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        # The `toml` extension (1.1+) registers taplo as an opt-in server, so it
        # only starts when listed here; crates-lsp adds Cargo.toml dependency
        # versions on top (it ignores every other TOML file). Same pair as
        # Neovim. tombi is excluded so a later extension cannot add a second
        # TOML server. Formatting stays on taplo's CLI over stdin, which formats
        # identically to the server and works before it has started.
        TOML = {
          language_servers = [ "taplo" "crates-lsp" "!tombi" "..." ];
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
          formatter = {
            external = {
              command = "${pkgs.taplo}/bin/taplo";
              arguments = [ "format" "-" ];
            };
          };
        };

        # crates-lsp's extension also claims Rust; it only reads Cargo.toml, so
        # keep it off .rs buffers.
        Rust = {
          language_servers = [ "rust-analyzer" "!crates-lsp" "..." ];
          tab_size = 4;
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        GraphQL = {
          format_on_save = "on";
          colorize_brackets = true;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          formatter = "prettier";
        };

        # Grammar from the `sql` extension; postgres-language-server (same
        # binary as Neovim's postgres_lsp) adds syntax errors and linting.
        # format_on_save is off: the server formats (lowercasing keywords),
        # and rewriting an applied SQLx migration changes its checksum, so
        # `sqlx migrate run` then refuses it. Neovim disables it the same way.
        SQL = {
          language_servers = [ "postgres-language-server" "..." ];
          format_on_save = "off";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        Dockerfile = {
          # The dockerfile extension registers two servers; run the pinned one
          # (the same docker-langserver Neovim uses) rather than downloading
          # Docker's docker-language-server alongside it.
          language_servers = [ "dockerfile-language-server" "!docker-language-server" "..." ];
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        "Markdown-Inline" = {
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        # ── Languages that arrive with an extension ─────────────────────
        # Zed has no grammar for these until the matching entry in
        # `auto_install_extensions` below is installed; these blocks configure
        # which of the servers each extension registers actually run.

        PHP = {
          # Zed's shipped order is ["phpactor", "!intelephense", ...]. This stack
          # standardises on Intelephense (CLAUDE.md), and it is also the server the
          # blade extension shares with Blade files, so the two are swapped round.
          # laravel adds route/view/config/env awareness on top.
          language_servers = [ "intelephense" "laravel" "!phpactor" "!phptools" "!phpantom" "..." ];
          tab_size = 4;
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        # Livewire components are Blade markup plus a PHP class, so they need no
        # separate server — this pair covers both halves.
        Blade = {
          language_servers = [ "intelephense" "laravel" "emmet-language-server" "..." ];
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
          formatter = {
            external = {
              command = "${pkgs.blade-formatter}/bin/blade-formatter";
              arguments = [ "--stdin" ];
            };
          };
        };

        # Django templates: djlsp and djls together, the same pair Neovim runs
        # (see neovim.nix for what each adds). Zed has no per-server switch for
        # completion, so tags and filters can be listed by both here. The
        # Python side of a Django project is covered by pyright + ruff.
        Django = {
          language_servers = [ "django-template-lsp" "django-language-server" "..." ];
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        LaTeX = {
          language_servers = [ "texlab" "..." ];
          formatter = "language_server";
          format_on_save = "on";
          soft_wrap = "editor_width";
          auto_indent = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
        };

        Swift = {
          language_servers = [ "sourcekit-lsp" "..." ];
          format_on_save = "on";
          formatter = {
            external = {
              command = "${pkgs.swiftformat}/bin/swiftformat";
              arguments = [ "--stdinpath" "$ZED_FILE" ];
            };
          };
          auto_indent = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
        };

        Kotlin = {
          language_servers = [ "kotlin-language-server" "..." ];
          format_on_save = "on";
          formatter = {
            external = {
              command = "${pkgs.ktlint}/bin/ktlint";
              arguments = [ "--format" "--stdin" "--log-level=none" ];
            };
          };
          auto_indent = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
        };

        Slint = {
          language_servers = [ "slint" "..." ];
          format_on_save = "on";
          formatter = "language_server";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        Terraform = {
          language_servers = [ "terraform-ls" "..." ];
          format_on_save = "on";
          formatter = "language_server";
          tab_size = 2;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        "Terraform Vars" = {
          language_servers = [ "terraform-ls" "..." ];
          format_on_save = "on";
          formatter = "language_server";
          tab_size = 2;
          ensure_final_newline_on_save = true;
        };

        # Helm chart templates. Go templating inside YAML: prettier would mangle
        # it, so format_on_save is off. See file_types.Helm below.
        Helm = {
          language_servers = [ "helm" "..." ];
          format_on_save = "off";
          tab_size = 2;
          auto_indent = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
        };

        # nginx site configs. nginx-language-server is completion + hover only:
        # it advertises no formatting capability and prettier has no nginx parser,
        # so the global format_on_save = "on" is turned off here rather than left
        # to fail on every save.
        Nginx = {
          language_servers = [ "nginx" "..." ];
          format_on_save = "off";
          tab_size = 4;
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        "Shell Script" = {
          language_servers = [ "bash-language-server" "..." ];
          format_on_save = "on";
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
          formatter = {
            external = {
              command = "${zedShfmt}";
              arguments = [ "{buffer_path}" ];
            };
          };
        };

        # Podman Quadlet units, from the `quadlet` extension (ini grammar).
        # Its own path suffixes cover all eight unit types, so unlike Neovim
        # there is no clash with systemd here.
        Quadlet = {
          language_servers = [ "quadlet-lsp" "..." ];
          format_on_save = "off";
          ensure_final_newline_on_save = true;
        };

        # The nix extension registers both nil and nixd. Zed runs nixd only;
        # nil stays on PATH for Neovim (modules/software/development.nix).
        Nix = {
          language_servers = [ "nixd" "!nil" "..." ];
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };

        Lua = {
          language_servers = [ "lua-language-server" "..." ];
          auto_indent = true;
          auto_indent_on_paste = true;
          show_completions_on_input = true;
          ensure_final_newline_on_save = true;
          colorize_brackets = true;
        };
      };

      # LSP settings.
      #
      # Every `binary` here is a `bin` call from the let block at the top of this
      # file, pinning the server to the store path that
      # modules/software/development.nix also puts on PATH. Servers with no pin
      # (eslint, rust-analyzer) are deliberately left to Zed / rustup.
      lsp = {
        # Named `pyright`, not `basedpyright`: the Python entry above enables
        # ["pyright" "ruff"], and settings under a server that is not running are
        # silently ignored — which is what happened to this block before.
        pyright = (bin "${pkgs.pyright}/bin/pyright-langserver" [ "--stdio" ]) // {
          settings = {
            "python.analysis" = {
              diagnosticsMode = "workspace";
              inlayHints = {
                callArgumentNames = false;
              };
            };
          };
        };

        ruff = (bin "${pkgs.ruff}/bin/ruff" [ "server" ]) // {
          initialization_options = {
            settings = {
              lint = { enable = true; };
              format = { enable = true; };
            };
          };
        };

        # Django templates (djlsp) — the Python side is pyright + ruff above.
        django-template-lsp = bin "${django-template-lsp}/bin/djlsp" [ ];
        ${linuxOnly "django-language-server"} = bin "${django-language-server}/bin/djls" [ "serve" ];

        # pytest fixtures. No arguments: stdio is its default.
        ${linuxOnly "pytest-language-server"} =
          bin "${pytest-language-server}/bin/pytest-language-server" [ ];

        # Podman Quadlet. Must stay argument-free: any argument is a CLI
        # subcommand, not an LSP flag.
        ${linuxOnly "quadlet-lsp"} = bin "${quadlet-lsp}/bin/quadlet-lsp" [ ];

        # PHP / Laravel / Livewire / Blade
        intelephense = (bin "${pkgs.intelephense}/bin/intelephense" [ "--stdio" ]) // {
          settings = {
            intelephense = {
              files.maxSize = 5000000;   # Laravel vendor/ trees are large
              environment.includePaths = [ "vendor" ];
            };
          };
        };
        ${linuxOnly "laravel"} = bin "${laravel-ls}/bin/laravel-ls" [ ];

        # TeX
        texlab = (bin "${pkgs.texlab}/bin/texlab" [ ]) // {
          settings = {
            texlab = {
              build = {
                executable = "latexmk";
                args = [ "-pdf" "-interaction=nonstopmode" "-synctex=1" "%f" ];
                onSave = false;
              };
              chktex.onOpenAndSave = true;
            };
          };
        };

        # Slint
        slint = bin "${pkgs.slint-lsp}/bin/slint-lsp" [ ];

        # Swift — sourcekit-lsp speaks stdio with no subcommand.
        # On macOS it comes with Xcode, like the Swift toolchain itself.
        sourcekit-lsp =
          if isLinux then bin "${pkgs.sourcekit-lsp}/bin/sourcekit-lsp" [ ]
          else bin "/usr/bin/xcrun" [ "sourcekit-lsp" ];

        # Kotlin — the server binary is `kotlin-language-server`, not `kotlin-ls`.
        kotlin-language-server =
          bin "${pkgs.kotlin-language-server}/bin/kotlin-language-server" [ ];

        # Shell
        bash-language-server = bin "${pkgs.bash-language-server}/bin/bash-language-server" [ "start" ];

        # Terraform / OpenTofu
        terraform-ls = (bin "${pkgs.terraform-ls}/bin/terraform-ls" [ "serve" ]) // {
          initialization_options = {
            experimentalFeatures = {
              validateOnSave = true;
              prefillRequiredFields = true;
            };
          };
        };

        # nginx. Unlike every other pin here this one is belt and braces: the
        # Zed `nginx` extension resolves its server with
        # worktree.which("nginx-language-server"), so PATH — i.e.
        # modules/software/development.nix — is what actually finds it. The pin
        # only takes effect on Zed versions that let settings override an
        # extension-provided server, and points at the same store path either way.
        nginx = bin "${pkgs.nginx-language-server}/bin/nginx-language-server" [ ];

        # HTML / CSS / JSON / YAML — one package provides the first three
        vscode-html-language-server =
          bin "${pkgs.vscode-langservers-extracted}/bin/vscode-html-language-server" [ "--stdio" ];
        vscode-css-language-server =
          bin "${pkgs.vscode-langservers-extracted}/bin/vscode-css-language-server" [ "--stdio" ];
        vscode-json-language-server =
          bin "${pkgs.vscode-langservers-extracted}/bin/vscode-json-language-server" [ "--stdio" ];
        # SchemaStore's catalog covers every YAML shape in these projects —
        # **/.github/workflows/*.yml, **/docker-compose.*.yml, lefthook.yml and
        # pnpm-workspace.yaml all have fileMatch entries — so enabling it is
        # enough and no per-schema mapping needs maintaining here. The catalog
        # and each schema are fetched over HTTPS on first use and cached; fully
        # offline, this degrades to plain syntax checking rather than breaking.
        yaml-language-server =
          (bin "${pkgs.yaml-language-server}/bin/yaml-language-server" [ "--stdio" ]) // {
            settings = {
              yaml = {
                schemaStore = {
                  enable = true;
                  url = "https://www.schemastore.org/api/json/catalog.json";
                };
                # Plain Kubernetes manifests, mapped by directory (k8sSchemaGlobs).
                schemas.kubernetes = k8sSchemaGlobs;
                validate = true;
                hover = true;
                completion = true;
              };
              # Matches the default nvim-lspconfig applies on the Neovim side.
              redhat = { telemetry = { enabled = false; }; };
            };
          };

        emmet-language-server =
          bin "${pkgs.emmet-language-server}/bin/emmet-language-server" [ "--stdio" ];

        # Docker / GraphQL / Prisma — same store paths Neovim runs.
        dockerfile-language-server =
          bin "${pkgs.dockerfile-language-server}/bin/docker-langserver" [ "--stdio" ];
        docker-compose =
          bin "${pkgs.docker-compose-language-service}/bin/docker-compose-langserver" [ "--stdio" ];
        graphql =
          bin "${pkgs.graphql-language-service-cli}/bin/graphql-lsp" [ "server" "-m" "stream" ];
        prisma-language-server =
          bin "${pkgs.prisma-language-server}/bin/prisma-language-server" [ "--stdio" ];

        # TOML / Cargo.toml. Zed core reads lsp.<id>.binary before the
        # extension runs, and then passes only these arguments, so each pin
        # repeats the extension's default arguments.
        taplo = bin "${pkgs.taplo}/bin/taplo" [ "lsp" "stdio" ];
        crates-lsp = bin "${pkgs.crates-lsp}/bin/crates-lsp" [ ];

        # PostgreSQL (.sql). Checking against a live schema needs a
        # postgres-language-server.jsonc with a `db` section in the project.
        postgres-language-server =
          bin "${pkgs.postgres-language-server}/bin/postgres-language-server" [ "lsp-proxy" ];

        # Helm. The extension wraps these settings as {"helm-ls": ...}; the
        # yamlls path keeps helm-ls's embedded YAML server on the store copy.
        helm = (bin "${pkgs.helm-ls}/bin/helm_ls" [ "serve" ]) // {
          settings = {
            yamlls.path = "${pkgs.yaml-language-server}/bin/yaml-language-server";
          };
        };

        # Nix / Lua — without a pin the lua extension downloads its own
        # lua-language-server release into ~/.local/share/zed.
        nixd = bin "${pkgs.nixd}/bin/nixd" [ ];
        lua-language-server = bin "${pkgs.lua-language-server}/bin/lua-language-server" [ ];

        rust-analyzer = {
          # rust-analyzer found via PATH: pkgs.rust-analyzer from
          # home/modules/claude.nix, ahead of rustup's proxy.
          initialization_options = {
            check = {
              command = "clippy";
            };
            diagnostics = {
              enable = true;
            };
            cargo = {
              allFeatures = true;
            };
            # Leptos server functions; inert outside Leptos. leptosfmt is set
            # per project in rust-analyzer.toml, not here (see neovim.nix).
            procMacro = {
              ignored = { leptos_macro = [ "server" ]; };
            };
          };
        };

        tailwindcss-language-server = (bin "${pkgs.tailwindcss-language-server}/bin/tailwindcss-language-server" [ "--stdio" ]) // {
          settings = {
            tailwindCSS = {
              emmetCompletions = true;
              classAttributes = [ "class" "className" "ngClass" ":class" "x-bind:class" ];
              experimental = {
                classRegex = [ "tw`([^`]*)`" "tw=\"([^\"]*)\"" ];
              };
            };
          };
        };

        # Zed 1.15 defaults TypeScript/TSX/JavaScript to
        # `["!typescript-language-server", "vtsls", "..."]`, so vtsls — not
        # typescript-language-server — is the server that actually runs, and any
        # `lsp.typescript-language-server` block here is dead config.
        #
        # Pinning `binary` to the nixpkgs vtsls stops Zed npm-installing its own
        # copy into ~/.local/share/zed/languages/vtsls on first use: same
        # @vtsls/language-server 0.3.0 + typescript 5.9.3, but present from the
        # first boot and without needing the network.
        vtsls = {
          binary = {
            path = "${pkgs.vtsls}/bin/vtsls";
            arguments = [ "--stdio" ];
          };
          # vtsls takes VS Code's TS/JS settings namespace rather than
          # typescript-language-server's `preferences` initialization_options.
          settings = {
            typescript = {
              preferences.importModuleSpecifier = "relative";
              suggest.autoImports = true;
            };
            javascript = {
              preferences.importModuleSpecifier = "relative";
              suggest.autoImports = true;
            };
          };
        };

        eslint = {
          settings = {
            codeActionOnSave = {
              enable = true;
              mode = "all";
            };
          };
        };
      };

      # Extensions Zed installs on startup. Zed only has grammars and language
      # servers for a language once its extension is present, so this list is what
      # actually turns the `languages` blocks above from inert config into working
      # support. Extensions are fetched from Zed's registry at runtime — the one
      # part of this setup Nix cannot pin. Servers with an `lsp` pin above run from
      # the store; github-actions (no nixpkgs package) and Docker's own
      # docker-language-server are downloaded by their extension, like eslint.
      #
      # The list mirrors the extensions installed on the Ubuntu desktop, plus the
      # Laravel/Swift/Kotlin/nginx/Slint additions. Ubuntu's `pylsp` is left out on
      # purpose: Python runs ["pyright" "ruff"] only, so it would never start.
      #
      # No Alpine.js language server exists for Zed (the registry carries only
      # `alpinejs-snippets`), and there is no htmx extension at all; Alpine's
      # `x-*` and htmx's `hx-*` attributes are plain HTML attributes, so the HTML
      # server and Tailwind's `:class`/`x-bind:class` handling above are what
      # cover them in Zed. Neovim gets a real htmx server — see neovim.nix.
      auto_install_extensions = {
        html = true;              # HTML (also Zed's own default)
        php = true;               # PHP — Intelephense / phpactor
        blade = true;             # Laravel Blade templates (and Livewire views)
        laravel-official = true;  # Laravel LSP, by Laravel
        django = true;            # Django templates — djlsp + djls
        pytest-language-server = true; # pytest fixtures
        quadlet = true;           # Podman Quadlet units — grammar + quadlet-lsp
        latex = true;             # LaTeX + BibTeX, texlab
        slint = true;             # Slint UI markup
        swift = true;             # Swift — grammar + sourcekit-lsp wiring
        kotlin = true;            # Kotlin — grammar + kotlin-language-server
        terraform = true;         # Terraform / OpenTofu HCL, terraform-ls
        nginx = true;             # nginx.conf, nginx-language-server
        toml = true;              # TOML — grammar + taplo (opt-in, enabled above)
        crates-lsp = true;        # Cargo.toml dependency versions
        postgres-language-server = true; # PostgreSQL — server for the `sql` grammar
        helm = true;              # Helm chart templates — grammar + helm_ls
        leptos = true;            # Leptos view! (RSTML) highlighting — grammar only
        log = true;               # Log files — syntax highlighting only
        alpinejs-snippets = true; # Alpine.js — snippets only, no LSP exists
        emmet = true;             # Emmet — the server Blade's list above names
        nix = true;               # Nix — grammar + nixd
        lua = true;               # Lua — grammar + lua-language-server
        dockerfile = true;        # Dockerfile — grammar + docker language servers
        docker-compose = true;    # docker-compose.yml language server
        github-actions = true;    # .github/workflows language server
        graphql = true;           # GraphQL — grammar + graphql-lsp
        prisma = true;            # Prisma schema — grammar + prisma server
        sql = true;               # SQL — grammar only
        xml = true;               # XML — grammar only
        json5 = true;             # JSON5 — grammar only
        make = true;              # Makefile — grammar only
        editorconfig = true;      # .editorconfig — grammar only
        codeowners = true;        # CODEOWNERS — grammar only
        git-firefly = true;       # .gitignore / .gitattributes / git config / rebase
        python-requirements = true; # requirements*.txt / constraints*.txt
        python-snippets = true;   # Python snippets
        pbxproj = true;           # Xcode project files (Swift work)
      };

      # Node used for Zed's own npm-installed language servers (eslint,
      # tailwindcss-language-server, yaml-language-server, prettier...). Without
      # this Zed downloads a private Node tarball into ~/.local/share/zed/node;
      # pinning both paths (Zed derives npm_path wrongly from path alone) keeps
      # those servers on the same nodejs the rest of the system uses.
      node = {
        path = "${pkgs.nodejs_26}/bin/node";
        npm_path = "${pkgs.nodejs_26}/bin/npm";
      };

      # File types
      # The nginx extension only claims paths ending in "nginx.conf", which in
      # these projects is one file out of six — the rest are docker/nginx/dev.conf,
      # deployment/nginx/staging.conf and nginx_full/nginx-site.conf. These globs
      # cover the layouts actually in use and mirror the patterns Neovim's own
      # filetype detection already applies.
      file_types = {
        Blade = [ "blade.php" ];
        # Zed globs cannot check for Chart.yaml the way Neovim's detection
        # does, so only the conventional chart locations are claimed here; a
        # chart elsewhere needs these in its project's .zed/settings.json.
        Helm = [
          "**/charts/*/templates/**/*.yaml"
          "**/charts/*/templates/**/*.yml"
          "**/charts/*/templates/**/*.tpl"
          "**/helm/*/templates/**/*.yaml"
          "**/helm/*/templates/**/*.yml"
          "**/helm/*/templates/**/*.tpl"
        ];
        Nginx = [
          "nginx.conf"
          "nginx*.conf"
          "*.nginx"
          "**/nginx/*.conf"
          "**/nginx_full/*.conf"
        ];
      };

      # Indent guides
      indent_guides = {
        enabled = true;
      };

      # Remote development on devtower-intel over the wg-devtower tunnel
      # (laptop-intel, modules/network/wireguard-devtower.nix) or work-mac's
      # WireGuard app (hosts/work-mac). The UI
      # runs here; files, git, terminals and language servers run on the
      # desktop. Zed connects through the `devtower` ssh alias, so the
      # passphrase prompt appears in Zed and the dev-server port forwards
      # come up with it. The desktop has the matching remote server
      # preinstalled (home/devtower-intel.nix). Open a project with
      # `zed ssh://devtower/~/Repos/<path>` or "Open Remote" in Zed.
      # This file is read-only, so Zed cannot add recent remote projects
      # here; pinned ones go in `projects`. ~/Repos is the desktop's whole
      # repository tree, for browsing; opening a single repository instead
      # keeps language servers and file watching to that project.
      ssh_connections = lib.optionals (!isLinux || (osConfig.networking.wireguard-devtower.enable or false)) [
        {
          host = "devtower";
          nickname = "devtower-intel";
          projects = [ { paths = [ "~/Repos" ]; } ];
        }
      ];
    };
  };

  # Zed tasks. lazysql opens in a terminal tab at the project root, where it
  # picks up a per-project .lazysql.toml; ctrl-alt-d below spawns it. Its
  # connections are not managed here because lazysql rewrites its config.
  home.file.".config/zed/tasks.json" = {
    force = true;
    text = builtins.toJSON [
      {
        label = "lazysql";
        command = "lazysql";
        cwd = "$ZED_WORKTREE_ROOT";
        use_new_terminal = true;
        allow_concurrent_runs = true;
        reveal = "always";
        hide = "on_success";
      }
    ];
  };

  # Zed keymap configuration
  home.file.".config/zed/keymap.json" = {
    force = true;  # Replace existing file/symlink
    text = builtins.toJSON [
      {
        context = "Workspace";
        bindings = {
          "ctrl-p" = "file_finder::Toggle";
          "ctrl-shift-p" = "command_palette::Toggle";
          "ctrl-`" = "terminal_panel::ToggleFocus";
          "ctrl-shift-`" = "workspace::NewTerminal";
          "ctrl-shift-e" = "project_panel::ToggleFocus";
          "ctrl-shift-g" = "git_panel::ToggleFocus";
          "ctrl-shift-m" = "diagnostics::Deploy";
          "ctrl-shift-o" = "outline_panel::ToggleFocus";
          "ctrl-\\" = "pane::SplitRight";
          "ctrl-shift-\\" = "pane::SplitDown";
          "ctrl-w" = "pane::CloseActiveItem";
          "ctrl-shift-w" = "workspace::CloseWindow";
          "ctrl-tab" = "pane::ActivateNextItem";
          "ctrl-shift-tab" = "pane::ActivatePreviousItem";
          "ctrl-k ctrl-s" = "zed::OpenKeymap";
          "ctrl-," = "zed::OpenSettings";
          "ctrl-alt-d" = [ "task::Spawn" { task_name = "lazysql"; } ];
        };
      }
      {
        context = "Editor";
        bindings = {
          "ctrl-d" = "editor::SelectNext";
          "ctrl-shift-k" = "editor::DeleteLine";
          "alt-up" = "editor::MoveLineUp";
          "alt-down" = "editor::MoveLineDown";
          "ctrl-shift-up" = "editor::AddSelectionAbove";
          "ctrl-shift-down" = "editor::AddSelectionBelow";
          "ctrl-/" = "editor::ToggleComments";
          "ctrl-l" = "editor::SelectLine";
          "ctrl-shift-l" = "editor::SplitSelectionIntoLines";
          "f12" = "editor::GoToDefinition";
          "shift-f12" = "editor::FindAllReferences";
          "f2" = "editor::Rename";
          "ctrl-." = "editor::ToggleCodeActions";
          "ctrl-space" = "editor::ShowCompletions";
          "ctrl-shift-space" = "editor::ShowSignatureHelp";
        };
      }
      {
        context = "Terminal";
        bindings = {
          "ctrl-shift-c" = "terminal::Copy";
          "ctrl-shift-v" = "terminal::Paste";
          "ctrl-shift-n" = "workspace::NewTerminal";
          "ctrl-shift-w" = "pane::CloseActiveItem";
          # Multi-line zsh commands, same as kitty (home/modules/kitty.nix):
          # shift-enter is Alt+Enter (zsh newline); ctrl-shift-enter types
          # `\` then Ctrl+V Ctrl+J. Nix has no \u escape, hence fromJSON.
          "shift-enter" = [ "terminal::SendText" ((builtins.fromJSON ''"\u001b"'') + "\r") ];
          "ctrl-shift-enter" = [ "terminal::SendText" ("\\" + (builtins.fromJSON ''"\u0016"'') + "\n") ];
        };
      }
      {
        context = "ProjectPanel && not_editing";
        bindings = {
          "a" = "project_panel::NewFile";
          "shift-a" = "project_panel::NewDirectory";
          "r" = "project_panel::Rename";
          "d" = "project_panel::Delete";
          "x" = "project_panel::Cut";
          "c" = "project_panel::Copy";
          "p" = "project_panel::Paste";
        };
      }
    ];
  };
}
