# Candidates for the i9-9900K / 32GiB / RTX 2080 Ti (11GiB).
# GGUF filenames and sizes checked against upstream on 2026-10-05.
#
# Pins (docs/LOCAL-LLM.md#model-integrity-and-sandboxing): `revision` is the
# Hugging Face commit, `files` the sha256 and size of every file loaded (all
# split parts) from the HF API at that commit, `chatTemplate` the template
# extracted from that GGUF and reviewed (config/llm-templates). Revisions,
# hashes and templates pinned 2026-12-24. To update a model, take all three
# from the new commit (`local-llm-fetch template URL -o FILE` extracts the
# template) and review the template diff before committing.
# Native context is preserved; successful full-context inference still needs
# testing on the actual GPU. Larger requested models are assessed in docs.
{
  "qwen3.8-27b" = {
    name = "Qwen3.8 27B (UD-IQ4_XS)";
    repo = "unsloth/Qwen3.8-27B-GGUF";
    file = "Qwen3.8-27B-UD-IQ4_XS.gguf";
    contextSize = 262144;
    revision = "4af51b3542f775b0a8e4b310bfb3f17e01c306c9";
    files = {
      "Qwen3.8-27B-UD-IQ4_XS.gguf" = {
        sha256 = "4b194b34ecec99fdfb74caef84445ccd01c987de87d96ae8ca50dc434b4b0a38";
        size = 14352911264;
      };
    };
    chatTemplate = ../../config/llm-templates/qwen3.8-27b.jinja;
  };
  "qwen3.6-27b" = {
    name = "Qwen3.6 27B (Q4_K_M)";
    repo = "unsloth/Qwen3.6-27B-GGUF";
    file = "Qwen3.6-27B-Q4_K_M.gguf";
    contextSize = 262144;
    revision = "82d411acf4a06cfb8d9b073a5211bf410bfc29bf";
    files = {
      "Qwen3.6-27B-Q4_K_M.gguf" = {
        sha256 = "5ed60d0af4650a854b1755bd392f9aef4872643dc25a254bc68043fa638392a0";
        size = 16817244384;
      };
    };
    chatTemplate = ../../config/llm-templates/qwen3.6-27b.jinja;
  };
  "qwen3.6-35b-a3b" = {
    name = "Qwen3.6 35B-A3B (UD-IQ4_XS)";
    repo = "unsloth/Qwen3.6-35B-A3B-GGUF";
    file = "Qwen3.6-35B-A3B-UD-IQ4_XS.gguf";
    contextSize = 262144;
    aliases = [ "unsloth/Qwen3.6-35B-A3B-GGUF:UD-IQ4_XS" ];
    # Leave GPU layers and tensor placement unset: either override disables
    # llama.cpp's --fit, which must account for the desktop's VRAM usage.
    # Tuned with llm-bench 2026-12-24/25 (docs/LOCAL-LLM-METRICS.md). KV cache
    # on the GPU (--kv-offload undoes the module's --no-kv-offload) and a
    # 512-token micro-batch; the module's 8 threads stay (16 cut decode by a
    # third). With --fit at the full 262k context and the 2GiB desktop margin:
    # prefill 327 / decode 34 t/s empty, 289 / 31 at 32k, against 128 / 13
    # empty with the module defaults (decode ~9 at 32k with a host KV cache).
    # --cache-ram 4096 halves llama-server's 8 GiB default RAM prompt cache.
    # In the 2026-12-26 session (llm-session 20261226-094615-tuned)
    # llama-swap.service sits under MemoryHigh 18G with no swap, and the
    # CPU-side expert weights are mmapped; once subagents pushed the ~180k
    # main context into the prompt cache, the kernel reclaimed the mmapped
    # weights instead and re-read them from disk (18G peak, 6.1T read),
    # and fresh prefill fell from ~220 to ~63 t/s. If a ~180k-token
    # snapshot no longer fits (main-session cache hits drop well below its
    # input after another request), try 6144; if memory.events `high`
    # still climbs, 2048. Testable without a rebuild:
    # just llama-start qwen3.6-35b-a3b --cache-ram N
    extraArgs = [ "--kv-offload" "--batch-size" "2048" "--ubatch-size" "512" "--cache-ram" "4096" ];
    revision = "a483e9e6cbd595906af30beda3187c2663a1118c";
    files = {
      "Qwen3.6-35B-A3B-UD-IQ4_XS.gguf" = {
        sha256 = "649d7508507b84638732c4f52c24c8b15843c6dca2f3ff793ae07c14a67ebbb3";
        size = 17730509792;
      };
    };
    chatTemplate = ../../config/llm-templates/qwen3.6-35b-a3b.jinja;
  };
  "glm-4.7-flash" = {
    name = "GLM 4.7 Flash (Q4_K_M, full context experimental)";
    repo = "unsloth/GLM-4.7-Flash-GGUF";
    file = "GLM-4.7-Flash-Q4_K_M.gguf";
    contextSize = 202752;
    # MLA cache support differs from ordinary GQA; keep the native cache type.
    cacheType = "f16";
    revision = "0d32489ecb9db6d2a4fc93bd27ef01519f95474d";
    files = {
      "GLM-4.7-Flash-Q4_K_M.gguf" = {
        sha256 = "29837ed2c0fc5f51981adf8ac8083fcf80743c598381f13e9f06cbad0498b174";
        size = 18312339808;
      };
    };
    chatTemplate = ../../config/llm-templates/glm-4.7-flash.jinja;
  };
  "gpt-oss-20b" = {
    name = "GPT OSS 20B (Q4_K_M / MXFP4 experts)";
    # Starting point from the Qwen3.6 bench (MoE; sliding-window layers keep
    # the KV small): KV on the GPU, 2048/512 batches, --fit. Not yet
    # benchmarked here.
    extraArgs = [ "--kv-offload" "--batch-size" "2048" "--ubatch-size" "512" ];
    repo = "unsloth/gpt-oss-20b-GGUF";
    file = "gpt-oss-20b-Q4_K_M.gguf";
    contextSize = 131072;
    revision = "d449b42d93e1c2c7bda5312f5c25c8fb91dfa9b4";
    files = {
      "gpt-oss-20b-Q4_K_M.gguf" = {
        sha256 = "c27536640e410032865dc68781d80a08b98f8db5e93575919af8ccc0568aeb4f";
        size = 11624759488;
      };
    };
    chatTemplate = ../../config/llm-templates/gpt-oss-20b.jinja;
  };
  "devstral-small-24b" = {
    name = "Devstral Small 2507 24B (Q4_K_M)";
    repo = "unsloth/Devstral-Small-2507-GGUF";
    file = "Devstral-Small-2507-Q4_K_M.gguf";
    contextSize = 131072;
    revision = "8d0c7eb7bf0142cc3b94c88450eddcc7720e4488";
    files = {
      "Devstral-Small-2507-Q4_K_M.gguf" = {
        sha256 = "5578b1cd0733b496cdb2d309d9a275de2ea31681793c8f05f70f3adfa65a26c4";
        size = 14333918432;
      };
    };
    chatTemplate = ../../config/llm-templates/devstral-small-24b.jinja;
  };
  "gemma4-26b-a4b" = {
    name = "Gemma 4 26B-A4B (UD-IQ4_XS)";
    repo = "unsloth/gemma-4-26B-A4B-it-GGUF";
    file = "gemma-4-26B-A4B-it-UD-IQ4_XS.gguf";
    contextSize = 262144;
    revision = "c099eb48e663fd284577b04978a94ffccb261841";
    files = {
      "gemma-4-26B-A4B-it-UD-IQ4_XS.gguf" = {
        sha256 = "babd1e389d386352f71600765d37390f7dc993fbfad6725caccf996ffe34aecf";
        size = 13597177568;
      };
    };
    chatTemplate = ../../config/llm-templates/gemma4-26b-a4b.jinja;
  };

  # Added 2026-12-24. HF scans clean, embedded chat templates read, no bytes
  # after the tensors.
  # Only these uploaders: lookalike "Uncensored"/"abliterated" GGUFs of these
  # models carried poisoned chat templates (JFrog, Malspark, Nov-Dec 2026).

  # Qwen4 MoE (qwen4exp, llama.cpp PR #33626): 35B total / 3B active, plus a
  # 20B n-gram "engram" table that is always the second split (10.73GiB).
  # UD-IQ4_XS (19.11GiB + table) is too much for 11GiB VRAM + the 20G cap, so
  # IQ3_XXS (16.03GiB) is the candidate. --lazy-mode reads the table's rows
  # from disk on demand instead of keeping them resident. Native context is
  # 1M; 262k keeps the host-side KV well inside the cap (10 of 40 layers
  # attend, 2 KV heads). Thinks by default; Apache-2.0.
  "qwen4-35b-a3b" = {
    name = "Qwen4 35B-A3B (UD-IQ3_XXS, engram lazy)";
    repo = "unsloth/Qwen4-35B-A3B-GGUF";
    file = "UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf";
    contextSize = 262144;
    # Starting point from the Qwen3.6 bench (same MoE layout, small KV): KV
    # on the GPU, 2048/512 batches, --fit with the 2GiB margin. Not yet
    # benchmarked on this model: just llm-bench qwen4-35b-a3b --as-served.
    extraArgs = [ "--lazy-mode" "on" "--kv-offload" "--batch-size" "2048" "--ubatch-size" "512" ];
    revision = "3260a77d6f04ad2a5b227b1915b6a1d148140fad";
    files = {
      "UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf" = {
        sha256 = "baf836c679dd4613b4a91948a70e9aa7ca7ce4f5195083f9e46b60b6c0cd9f30";
        size = 17214963808;
      };
      "UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00002-of-00002.gguf" = {
        sha256 = "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4";
        size = 11520258240;
      };
    };
    chatTemplate = ../../config/llm-templates/qwen4-35b-a3b.jinja;
  };

  # NVIDIA Nemotron-Labs Cascade-3 (nemotron_h_moe: Mamba-2 + MoE, 6 of 52
  # layers attend): 31.6B total / 3B active, agentic coding, OpenMDW-1.1.
  # No official or unsloth GGUF; bartowski's (llama.cpp b13560) has no IQ4_XS
  # because most rows fall back to 32-wide types, so Q4_0 is the 4-bit pick.
  # Native context 1M; 262k is ~0.75GiB of f16 KV.
  "cascade-3-30b-a3b" = {
    name = "Nemotron-Labs Cascade-3 30B-A3B (Q4_0)";
    # Starting point from the Qwen3.6 bench (MoE, ~0.75GiB q8 KV at 262k):
    # KV on the GPU, 2048/512 batches, --fit. Not yet benchmarked here.
    extraArgs = [ "--kv-offload" "--batch-size" "2048" "--ubatch-size" "512" ];
    repo = "bartowski/Nemotron-Labs-Cascade-3-30B-A3B-GGUF";
    file = "Nemotron-Labs-Cascade-3-30B-A3B-Q4_0.gguf";
    contextSize = 262144;
    revision = "c7f1d2f6a84bee199e8f31f2d7ae92b308beb1f5";
    files = {
      "Nemotron-Labs-Cascade-3-30B-A3B-Q4_0.gguf" = {
        sha256 = "5cbf353d79c5ce80c30d2ff8b55024e7f7f0391c7cdf233e061ec053b658c3c9";
        size = 18272333056;
      };
    };
    chatTemplate = ../../config/llm-templates/cascade-3-30b-a3b.jinja;
  };

  # Nanbeige4.3 3B (nanbeige: looped llama-style, 22 layers run twice):
  # small, fast model for emails, docs, research and first-pass summaries.
  # Vendor's own GGUF; Q6_K is their recommended, quantisation-aware file.
  # Native context 512k, but every token is cached in 44 layer passes
  # (~88KiB/token at q8_0). Served at 32k so weights and KV cache both fit on
  # the GPU: at the vendor's 64k (~5.5GiB of cache) --fit pushed layers to the
  # CPU and decode fell to 8 t/s. llm-bench 2026-12-27, KV on the GPU
  # (--kv-offload undoes the module-wide --no-kv-offload), 2048/512 batches:
  # 32k fit = prefill 2640 / decode 76.5 t/s empty, 866 / 36.7 at 16k, the
  # same as forcing every layer onto the GPU. English/Chinese; Apache-2.0.
  "nanbeige4.3-3b" = {
    name = "Nanbeige4.3 3B (Q6_K)";
    repo = "Nanbeige/Nanbeige4.3-3B-GGUF";
    file = "Nanbeige4.3-3B-Q6_K.gguf";
    contextSize = 32768;
    extraArgs = [ "--kv-offload" "--batch-size" "2048" "--ubatch-size" "512" ];
    revision = "fe50591c889c2beeb957f0bc39a9bec23783846f";
    files = {
      "Nanbeige4.3-3B-Q6_K.gguf" = {
        sha256 = "5d89fb9600b8ffa82a5291f13b5f1f7f6a3ff38d1c6158668621fbbff4bfca1c";
        size = 3722832480;
      };
    };
    chatTemplate = ../../config/llm-templates/nanbeige4.3-3b.jinja;
  };
}
