{ config, lib, pkgs, ... }:

# Local LLM inference: llama.cpp built with CUDA (nvcc) + OpenBLAS, for hosts
# with an NVIDIA GPU. Imported by modules/software/development.nix, so the
# options exist from the dev stage upward on every host (off unless the host
# enables them); the minimal and desktop stages never have them.
#
#   devtower-intel  RTX 2080 Ti (Turing)                    cudaCapabilities = [ "7.5" ]
#                   enabled in hosts/devtower-intel/local-llm.nix, which
#                   mkDevtowerIntel (flake.nix) adds to dev/productivity/
#                   creative/full only
#   AI-02/devtower  RTX PRO 6000 Blackwell                  cudaCapabilities = [ "12.0" ]
#                   once its NVIDIA card is configured (NVIDIA driver alongside
#                   amd-desktop.nix), add to
#                   hosts/devtower/configuration-{dev,productivity,creative,full}.nix:
#                     services.localLlm = { enable = true; cudaCapabilities = [ "12.0" ]; };
#                   devtower-intel layers on those same files, which is why its
#                   own file sets the capability with mkForce.
#
# WHY A LOCAL BUILD
#
# cache.nixos-cuda.org has nixpkgs' CUDA llama-cpp, but that build has BLAS
# off: nixpkgs defaults blasSupport to false whenever any GPU backend is on.
# CUDA + OpenBLAS is not cached anywhere, so this is compiled locally with nvcc
# (a deliberate choice over the cached CUDA-only build). The CUDA
# redistributables themselves — nvcc, cudart, cuBLAS — are unchanged and are
# never compiled: cache.nixos.org does not carry unfree packages, so they are
# fetched from NVIDIA and only unpacked and patched locally (add
# cache.nixos-cuda.org to nix-settings.nix to skip even that). nixpkgs' default
# would also compile the CUDA kernels for every capability CUDA 12.9 targets by
# default (7.5 through 12.1, nine architectures); one architecture is a
# fraction of that nvcc time and of libggml-cuda.so's size.
#
# BUILD MEMORY
#
# Every nixpkgs bump rebuilds this locally, and each nvcc/cicc job takes about
# 2 GB of RAM. nix-settings.nix sets `cores = 0` (all of them), which would run
# `ninja -j16` over the CUDA objects on the i9-9900K: roughly 25-30 GB on a
# 32 GB machine, the same kind of out-of-memory kill that once took the whole
# desktop session down. preBuild below caps this one package at `buildJobs` jobs (4
# peaked at about 8 GiB) however high nix.settings.cores or --cores is.
#
# Where the build runs decides what else can cap it. `sudo nixos-rebuild` (what
# `just rebuild` runs) builds as root, and root uses the store directly rather
# than the daemon, so the builders stay in the calling terminal's cgroup; for a
# hard ceiling on top, run it as
#   sudo systemd-run --scope -p MemoryMax=16G -p MemorySwapMax=0 -- \
#     nixos-rebuild switch --flake .#devtower-intel-dev --max-jobs 1
# (stop llama-server first). Builds started as a user (`nix build`,
# `nixos-rebuild --sudo`) run inside nix-daemon.service instead, which
# hosts/devtower-intel/local-llm.nix caps; a `systemd-run --user --scope`
# wrapper does not reach those.
#
# CUDA ARCHITECTURES ARE PER PACKAGE
#
# Setting nixpkgs.config.cudaCapabilities (or cudaSupport) globally would
# rebuild every CUDA-aware package in the system for that GPU and lose the
# cache for all of them. Instead only this package's view of the CUDA package
# set is changed: `flags.cmakeCudaArchitecturesString`, the one value
# llama-cpp's derivation reads for CMAKE_CUDA_ARCHITECTURES. overrideScope
# leaves every other member of the set untouched, so nvcc, cudart and cuBLAS
# evaluate to the same derivations as the default set. "12.0" becomes "120",
# which llama.cpp's CMake turns into 120a (the architecture-specific target the
# Blackwell FP4 tensor-core instructions need).
#
# CPU side: GGML_NATIVE stays off and GGML_CPU_ALL_VARIANTS stays on (nixpkgs'
# defaults), so the CPU backend picks its AVX2/AVX-512/… variant at runtime
# instead of being compiled for the build machine with -march=native.
#
# OPENBLAS
#
# nixpkgs' `blas` is a generic wrapper, which leaves llama.cpp's
# GGML_BLAS_VENDOR at "Generic". Built against OpenBLAS directly with the
# vendor set to "OpenBLAS" instead, the BLAS backend calls
# openblas_set_num_threads() with llama.cpp's own thread count before every
# BLAS matrix multiplication, so OpenBLAS follows -t/-tb rather than starting
# one thread per logical CPU on top of ggml's. openblasCompat, not openblas: on
# x86_64 nixpkgs' `openblas` is ILP64 (64-bit integers); openblasCompat is the
# LP64 build that `blas` itself wraps. It is threaded with OpenMP, like ggml's
# CPU backend.
#
# Leave OPENBLAS_NUM_THREADS (and OMP_NUM_THREADS) unset: ggml sets OpenBLAS's
# thread count itself before every BLAS matrix multiplication, so the variable
# would only change the size of the pool OpenBLAS starts with. Tune threads
# with llama-server's -t/-tb instead (8 physical cores on the i9-9900K).
#
# The trade-off with a GPU present: BLAS takes plain matrix multiplications of
# at least 32×32×32 whose weights are in CPU memory, which is exactly the work
# ggml would otherwise hand to the GPU. The scheduler only offloads a
# CPU-resident weight's batch to CUDA when that weight belongs to the CPU
# backend, and BLAS (an "accelerator" backend, ranked between the GPU and the
# CPU) claims those weights first. For a dense model that does not fit in VRAM
# (partial -ngl, -ot …=CPU, or --fit shrinking -ngl), prompt processing then
# runs on OpenBLAS: 2.2-2.5× slower than without the BLAS backend, measured
# with a small F32 test model on the RTX 2080 Ti, and likely worse with
# quantised weights, which BLAS first converts to F32. Generation (one token at
# a time) never qualifies. An alternative Qwen3.6-35B-A3B tuning strategy
# avoids this:
# -ngl 99 puts every dense weight on the GPU, and the experts that --n-cpu-moe
# keeps on the CPU run through MUL_MAT_ID, which the BLAS backend does not
# take, so they are handled exactly as in a CUDA-only build. That placement
# is an optional tuning example, not the full-context configuration here:
# automatic fitting requires leaving explicit placement overrides unset.
# llama.cpp has no
# runtime switch for this; `blas = false` builds CUDA only.
#
# SERVING: llama-swap loads one model on demand behind the loopback endpoint.
# Model weights are runtime cache data, not part of a Nix rebuild. See
# docs/LOCAL-LLM.md for memory estimates, migration and full-context validation.
#
# MODEL SUPPLY CHAIN (docs/LOCAL-LLM.md#model-integrity-and-sandboxing)
#
# Every catalogue entry pins a Hugging Face revision, the sha256 and size of
# each file it loads (every split part), and a reviewed chat template from
# config/llm-templates. Downloads happen only in local-llm-fetch@<model>.service
# (`just llama-fetch`), which hashes while it downloads and links the verified
# blob into llama.cpp's cache layout. llama-swap itself has no network beyond
# loopback (IPAddressDeny=any), runs llama-server with --offline, and starts
# it through `local-llm-fetch run`, which refuses a model whose files do not
# resolve to the pinned blobs. --chat-template-file replaces the GGUF's
# embedded template, the part poisoned uploads have abused.

let
  cfg = config.services.localLlm;

  localLlmFetch = pkgs.callPackage ../../pkgs/local-llm-fetch.nix { };

  # The model cache. Owned by llm-models, the user only the fetch and verify
  # units run as; llama-swap and llm-bench read it through the group and
  # cannot change it, so a compromised llama-server cannot swap a model file
  # under the pin check. llama.cpp's Hugging Face layout (LLAMA_CACHE).
  modelUser = "llm-models";
  modelCacheRoot = "/var/cache/local-llm-models";
  modelCache = "${modelCacheRoot}/huggingface/hub";

  # Shared sandbox for the fetch and verify template units. "all" as the
  # instance verifies every fetched model.
  fetchUnit = { description, command, network }: {
    inherit description;
    after = lib.optional network "network-online.target";
    wants = lib.optional network "network-online.target";
    environment.LLAMA_CACHE = modelCache;
    serviceConfig = {
      Type = "oneshot";
      # %I: the unescaped instance (systemd-escape turns "-" into \x2d).
      ExecStart = "${lib.getExe localLlmFetch} ${command} %I";
      User = modelUser;
      Group = modelUser;
      CacheDirectory = "local-llm-models";
      # Group-readable for llama-swap and llm-bench (SupplementaryGroups), not
      # writable: directories 0750, files 0640, blobs 0444.
      CacheDirectoryMode = "0750";
      Slice = "compute.slice";
      CPUWeight = 25;
      IOWeight = 25;
      # Written blobs pass through the page cache, which is reclaimed under
      # this cap rather than counted against the slice's model budget.
      MemoryMax = "2G";
      MemorySwapMax = "0";
      UMask = "0027";
      CapabilityBoundingSet = "";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      PrivateIPC = true;
      PrivateNetwork = !network;
      ProtectClock = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectControlGroups = true;
      ProtectProc = "invisible";
      ProcSubset = "pid";
      # AF_NETLINK: glibc's getaddrinfo reads interface addresses through it.
      RestrictAddressFamilies = if network then [ "AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK" ] else [ "AF_UNIX" ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" "~@privileged" "~@resources" ];
    };
  };

  # "7.5" -> "75"; the same mapping nixpkgs uses to build the string itself
  cudaArchitectures = lib.concatMapStringsSep ";" (lib.replaceStrings [ "." ] [ "" ]) cfg.cudaCapabilities;

  supportedCudaCapabilities = pkgs.cudaPackages.backendStdenv.supportedCudaCapabilities;
  unsupportedCudaCapabilities = lib.subtractLists supportedCudaCapabilities cfg.cudaCapabilities;

  llama-cpp =
    (pkgs.llama-cpp.override (
      {
        cudaSupport = true;
        cudaPackages = pkgs.cudaPackages.overrideScope (
          _: prev: {
            flags = prev.flags // {
              cmakeCudaArchitecturesString = cudaArchitectures;
            };
          }
        );
      }
      # nixpkgs turns BLAS off whenever a GPU backend is on; turn it back on
      // lib.optionalAttrs cfg.blas {
        blasSupport = true;
        blas = pkgs.openblasCompat;
      }
    )).overrideAttrs
      (prev: {
        cmakeFlags = prev.cmakeFlags ++ lib.optional cfg.blas (lib.cmakeFeature "GGML_BLAS_VENDOR" "OpenBLAS");

        # At most `buildJobs` nvcc/cicc jobs at once (see BUILD MEMORY above).
        # stdenv has already turned cores = 0 into the CPU count by now, and
        # ninjaBuildPhase reads NIX_BUILD_CORES for -j after running preBuild.
        preBuild = (prev.preBuild or "") + ''
          if [ "$NIX_BUILD_CORES" -gt ${toString cfg.buildJobs} ]; then
            echo "llama-cpp: limiting the build to ${toString cfg.buildJobs} jobs (NIX_BUILD_CORES was $NIX_BUILD_CORES)"
            NIX_BUILD_CORES=${toString cfg.buildJobs}
          fi
        '';
      });
in
{
  options.services.localLlm = {
    enable = lib.mkEnableOption "llama.cpp (llama-cli, llama-server, …) built locally with CUDA (and OpenBLAS, see `blas`)";

    cudaCapabilities = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "7.5" ];
      description = ''
        CUDA compute capabilities to compile llama.cpp's kernels for: the
        GPU(s) in this host only ("7.5" for an RTX 2080 Ti, "12.0" for an RTX
        PRO 6000 Blackwell). Applies to this package alone, never to
        nixpkgs.config.
      '';
    };

    blas = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Build the OpenBLAS backend alongside CUDA. With a GPU present it takes
        dense matrix multiplications whose weights are in CPU memory away from
        GPU offload (see OPENBLAS at the top of this file); false builds CUDA
        only.
      '';
    };

    buildJobs = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = ''
        Most compile jobs the llama.cpp build runs at once, whatever
        nix.settings.cores says. Each nvcc/cicc job needs about 2 GB of RAM;
        4 peaked at about 8 GiB on devtower-intel (32 GB).
      '';
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address llama-swap listens on, also used by OpenCode. Loopback by
        default. Binding a WireGuard address requires ordering after its tunnel.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port llama-server listens on (its own default is 8080).";
    };

    serverEnable = lib.mkEnableOption "on-demand local models through llama-swap";

    models = lib.mkOption {
      default = { };
      description = "GGUF models offered to OpenCode through llama-swap.";
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          name = lib.mkOption { type = lib.types.str; };
          repo = lib.mkOption { type = lib.types.str; };
          file = lib.mkOption { type = lib.types.str; };
          contextSize = lib.mkOption { type = lib.types.ints.positive; };
          cacheType = lib.mkOption { type = lib.types.str; default = "q8_0"; };
          aliases = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
          extraArgs = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
          revision = lib.mkOption {
            type = lib.types.strMatching "[0-9a-f]{40}";
            description = "Hugging Face commit the files are fetched at (`refs/main` in the cache).";
          };
          files = lib.mkOption {
            description = "Every file the model loads (`file` and all its split parts), keyed by path in the repository.";
            type = lib.types.attrsOf (lib.types.submodule {
              options = {
                sha256 = lib.mkOption { type = lib.types.strMatching "[0-9a-f]{64}"; };
                size = lib.mkOption { type = lib.types.ints.positive; };
              };
            });
          };
          chatTemplate = lib.mkOption {
            type = lib.types.path;
            description = "Reviewed Jinja chat template passed as --chat-template-file instead of the GGUF's embedded one.";
          };
        };
      });
    };

    defaultModel = lib.mkOption {
      type = lib.types.str;
      default = "qwen3.6-35b-a3b";
      description = "Default local model key for OpenCode.";
    };

    memoryHigh = lib.mkOption { type = lib.types.str; default = "18G"; };
    memoryMax = lib.mkOption { type = lib.types.str; default = "20G"; };

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = llama-cpp;
      defaultText = lib.literalMD "llama-cpp with CUDA (for `cudaCapabilities` only) and, with `blas`, OpenBLAS";
      description = "The llama.cpp build this module installs.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.mapAttrsToList (id: model: {
      assertion = builtins.hasAttr model.file model.files;
      message = "services.localLlm.models.${id}: files must pin ${model.file} (and every split part).";
    }) cfg.models ++ [
      {
        assertion = cfg.cudaCapabilities != [ ];
        message = "services.localLlm.cudaCapabilities is empty: list this host's GPU capability, e.g. [ \"7.5\" ] for an RTX 2080 Ti.";
      }
      {
        assertion = unsupportedCudaCapabilities == [ ];
        message = "services.localLlm.cudaCapabilities: ${lib.concatStringsSep ", " unsupportedCudaCapabilities} not supported by CUDA ${pkgs.cudaPackages.cudaMajorMinorVersion} (supported: ${lib.concatStringsSep ", " supportedCudaCapabilities}).";
      }
      {
        assertion = !cfg.serverEnable || builtins.hasAttr cfg.defaultModel cfg.models;
        message = "services.localLlm.defaultModel must name a configured model when serverEnable is true.";
      }
    ];

    environment.systemPackages = [ cfg.package ] ++ lib.optional cfg.serverEnable localLlmFetch ++ lib.optional cfg.serverEnable (pkgs.writeShellApplication {
      name = "local-llm-control";
      runtimeInputs = [ pkgs.python3 pkgs.systemd ];
      text = ''
        exec ${pkgs.python3}/bin/python ${../../scripts/local-llm-control.py} "$@"
      '';
    }) ++ lib.optional cfg.serverEnable (pkgs.callPackage ../../pkgs/local-llm-stats.nix { });
    environment.etc."local-llm/control.json" = lib.mkIf cfg.serverEnable {
      text = builtins.toJSON {
        defaultModel = cfg.defaultModel;
        catalog = cfg.models;
        settings = config.services.llama-swap.settings;
        swapBinary = lib.getExe config.services.llama-swap.package;
        listen = "${cfg.host}:${toString cfg.port}";
        url = "http://${cfg.host}:${toString cfg.port}";
        # For local-llm-stats bench: the same llama-bench build, model cache
        # and memory ceiling llama-swap runs with.
        llamaBench = "${cfg.package}/bin/llama-bench";
        # Pin check run before llama-bench and llama-server (scripts/local-llm-fetch.py).
        fetchBinary = lib.getExe localLlmFetch;
        llamaCache = modelCache;
        # llm-bench runs llama-bench as the calling user with this group: it
        # reads the cache, never as root.
        modelGroup = modelUser;
        memoryHigh = cfg.memoryHigh;
        memoryMax = cfg.memoryMax;
      };
    };

    services.llama-swap = lib.mkIf cfg.serverEnable {
      enable = true;
      listenAddress = cfg.host;
      port = cfg.port;
      openFirewall = false;
      settings = {
        # Loading a 15-20GB GGUF on the CPU can be slow. Downloads may need
        # longer still: pre-populate the cache if the first request times out.
        healthCheckTimeout = 1800;
        globalTTL = 300;
        logToStdout = "both";
        # The activity log (one row per request: tokens, speeds) that
        # `just llm-session` reads. It is in memory and capped at 1000 rows by
        # default; rows are a few hundred bytes, so keep a long session's
        # worth. Not store.path (on disk, survives restarts): nixpkgs checks
        # the config with `llama-swap -validate` in the build sandbox, which
        # rejects a store directory it cannot write, such as /var/cache.
        metricsMaxInMemory = 20000;
        # The default group router unloads the old model before loading another.
        models = lib.mapAttrs (id: model: {
          cmd = lib.escapeShellArgs ([
            # Refuses to exec llama-server unless every file resolves to its
            # pinned blob (cheap: names and sizes; `just llama-verify` re-hashes).
            (lib.getExe localLlmFetch) "run" id "--"
            "${cfg.package}/bin/llama-server"
            "--host" "127.0.0.1" "--port" "\${PORT}"
            "--hf-repo" model.repo "--hf-file" model.file
            "--alias" id
            "--ctx-size" (toString model.contextSize)
            # --fit must not silently shrink the requested context.
            "--fit-ctx" (toString model.contextSize)
            "--fit" "on" "--fit-target" "2048"
            "--parallel" "1" "--threads" "8" "--threads-batch" "8"
            "--batch-size" "256" "--ubatch-size" "128"
            "--flash-attn" "on" "--jinja"
            # Host KV avoids consuming all of the 2080 Ti's VRAM at full ctx.
            "--no-kv-offload"
            "--cache-type-k" model.cacheType "--cache-type-v" model.cacheType
            # Never download (llama-swap has no network); only the pinned
            # model file, no automatic mmproj/draft sidecars.
            "--offline" "--no-mmproj"
            "--chat-template-file" "${model.chatTemplate}"
          ] ++ model.extraArgs);
          proxy = "http://127.0.0.1:\${PORT}";
          # Admit overlapping foreground/background client requests so the
          # upstream server can queue them behind its single inference slot.
          # A limit of 1 rejects the second request with HTTP 429 immediately.
          concurrencyLimit = 10;
          inherit (model) aliases;
        }) cfg.models;
      };
    };

    systemd.services.llama-swap = lib.mkIf cfg.serverEnable {
      # Models come from the pinned cache, not llama-swap's own (nixpkgs) one.
      environment.LLAMA_CACHE = lib.mkForce modelCache;
      serviceConfig = {
        MemoryHigh = cfg.memoryHigh;
        MemoryMax = cfg.memoryMax;
        MemorySwapMax = "0";
        OOMPolicy = "kill";
        # Stop after OOM/failure rather than repeatedly reloading a failing model.
        Restart = lib.mkForce "no";
        CPUWeight = 25;
        IOWeight = 25;
        # Reads the model cache through the group, read-only (ProtectSystem=
        # strict already, made explicit): it cannot alter a pinned blob.
        SupplementaryGroups = [ modelUser ];
        # "-": the directory only exists after the first fetch.
        ReadOnlyPaths = [ "-${modelCacheRoot}" ];
        # Loopback only: OpenCode reaches it on 127.0.0.1, and llama-server
        # runs --offline. A compromised model loader cannot call out.
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
        # Not ProtectClock or PrivateDevices: either installs a device allow
        # list, which would cut llama-server off from /dev/nvidia*.
        ProtectKernelLogs = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        UMask = "0077";
      };
    };

    users.users.${modelUser} = lib.mkIf cfg.serverEnable {
      isSystemUser = true;
      group = modelUser;
      description = "Owner of the pinned local model cache";
    };
    users.groups.${modelUser} = lib.mkIf cfg.serverEnable { };

    # The only way models enter the cache: one oneshot per model, as
    # llm-models, with network access but nothing else. `just llama-fetch MODEL`.
    systemd.services."local-llm-fetch@" = lib.mkIf cfg.serverEnable (fetchUnit {
      description = "Fetch and verify local model %i";
      command = "fetch";
      network = true;
    });
    # Re-hash cached files against the pins, offline. `just llama-verify`.
    systemd.services."local-llm-verify@" = lib.mkIf cfg.serverEnable (fetchUnit {
      description = "Verify cached local model %i";
      command = "verify";
      network = false;
    });
  };
}
