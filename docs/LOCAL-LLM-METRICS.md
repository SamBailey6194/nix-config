# Measuring local models: sessions and benchmarks

Two commands for refining how the local models on devtower-intel are used
(i9-9900K, 32 GB, RTX 2080 Ti 11 GB). Both come from `local-llm-stats`,
installed with `local-llm-control` from the dev stage up
(`modules/software/local-llm.nix`, `pkgs/local-llm-stats.nix`).

| Command | What it measures |
|---------|------------------|
| `just llm-session ...` | Real use: tokens, cache hits and speeds per model between a start and a stop, read from llama-swap's activity log |
| `just llm-bench ...` | Repeatable speed: `llama-bench` on one catalogue model with chosen flags, plus GPU and CPU temperatures, clocks and power |

Serving, model choice and `just llama-*` are in [LOCAL-LLM.md](LOCAL-LLM.md).

## Workflow

### 1. Measure a working session

```bash
just llm-session start opencode-refactor   # writes a marker, nothing else
# ... use OpenCode (or anything on http://127.0.0.1:8080/v1) ...
just llm-session report                     # interim report; session stays open
just llm-session stop                       # final report; closes the session
```

`report` and `stop` print one row per model and a `TOTAL` row:

| Column | Meaning |
|--------|---------|
| requests / errors | Proxied requests; errors are HTTP 4xx/5xx (499 = client hung up) or requests with no usage reported |
| input | Whole prompt, cached tokens included |
| cached | Part of `input` served from llama-server's prompt cache (not processed again) |
| output | Generated tokens, reasoning included |
| reasoning | Thinking share of `output` |
| total | input + output |
| prefill t/s mean / median | Prompt processing rate over the *uncached* tokens, per request |
| decode t/s mean / median | Generation rate, prefill time excluded, per request |
| duration | Sum of request durations |

`n/a` means no request in that group reported the value. llama-swap stores
`-1` for a value the server did not report (speeds, and `cache_tokens` and
`reasoning_tokens` when the usage block lacks them); those are left out of
sums, means and medians. Failed requests (the `errors` column) keep Go's zero
values instead: 0 tokens and 0 t/s. Speeds of 0 or less are left out of
means and medians, as llama-swap's own statistics do, so failures cannot
drag them down; their 0 token counts stay in the sums, where they add
nothing.

Other session commands:

```bash
just llm-session list                       # past sessions with request and token totals
just llm-session report 20261221-0930       # a saved session (id, id prefix or name)
just llm-session compare baseline tuned     # two sessions side by side
```

Only one session is open at a time.

### 2. Benchmark a model with different flags

Free the GPU first: llm-bench refuses while llama-swap has a model loaded,
because that model holds most of the 11 GB card (`--force` overrides).

```bash
just llama-stop                                    # stops the llama-swap service; clears runtime tuning
just llm-bench gpt-oss-20b                         # -p 512 -n 128 -r 3, auto fit
just llm-bench gpt-oss-20b -fa on,off              # comma lists sweep a flag
just llm-bench qwen3.6-35b-a3b -ngl 99 -ncmoe 16,20,24
just llm-bench qwen3.6-35b-a3b -ctk q8_0 -ctv q8_0 -ub 128,256,512
just llm-bench qwen3.6-35b-a3b --as-served         # the catalogue's own server flags
just llm-bench --compare qwen3.6-35b-a3b           # recent runs of that model
just llm-bench --list                              # every saved run
just llama-auto                                    # back to on-demand serving
```

Defaults: `-p 512 -n 128 -r 3 -o json`. Any other llama-bench flag passes
through (`-ngl`, `-fa`, `-ctk/-ctv`, `-ot`, `-ncmoe`, `-t`, `-b/-ub`, `-d`,
`-nkvo`, ...; `llama-bench --help` lists them). `-o`, `-m` and `-hf*` are set
by the tool. Put MODEL first.

- **Placement.** Without `-ngl`, `-ncmoe`, `-ot`, `-ts` or `-fitt`,
  llm-bench adds `-fitt 2048`: llama.cpp fits the model to free VRAM leaving
  2 GiB for the desktop. Any explicit placement flag turns that off
  (llama-bench's fitting replaces `-ngl`/`-ot`). `-fitc` is not a placement
  flag here: on its own llama-bench would fit with no margin at all, so the
  `-fitt 2048` default is still added.
- **Fit context.** That default fit only reserves context for the tokens the
  test processes (`-p + -n + -d`, 640 by default), not the context llama-server
  serves with, so it can put more of the model on the GPU than serving does
  and report faster speeds. Only `--as-served` (which passes the catalogue's
  `--fit-ctx` as `-fitc`) or an explicit `-fitc N` matches serving.
- **`--as-served`** translates the catalogue's llama-server command
  (`--threads`, `--batch-size`, `--ubatch-size`, `--flash-attn`,
  `--no-kv-offload`, cache types, `--fit-target`, `--fit-ctx`) into
  llama-bench flags, then appends yours; flags with no llama-bench equivalent
  (`--threads-batch`) are listed. `--fit-ctx` makes the run reserve the full
  native context, as serving does.
- **Model.** llama-bench finds the GGUF in llama-swap's cache by repo and file
  (`-hf ... -hff ... --offline`), exactly as llama-server does, and never
  downloads. Fetch a model once with `just llama-fetch MODEL` (or `just llama-start MODEL`); llm-bench also runs the pin check (docs/LOCAL-LLM.md#model-integrity-and-sandboxing). A
  `.gguf` path also works in place of a catalogue key, including one under
  /home (the service sees /home read-only).
- **Where it runs.** The cache belongs to the `llm-models` user and is not
  world-readable, so the run asks for sudo to start a transient service as
  you, with the cache's group (never as root): `compute.slice` (the
  slice llama-swap and nix-daemon share, 22G ceiling), llama-swap's own
  `MemoryHigh`/`MemoryMax` (18G/20G) and no swap, CPU/IO weight 25,
  `ProtectSystem=strict`, `PrivateNetwork`. A benchmark therefore cannot
  starve the desktop any more than inference can, and cannot write to the
  cache. Ctrl+C stops the unit.
- **Sensors.** While it runs, `nvidia-smi` and coretemp are sampled once a
  second; the report shows peak GPU temperature, mean SM clock, mean and
  peak power, peak VRAM, peak CPU package temperature and mean CPU clock.

## Reading the numbers

- **Prefill vs decode.** Prefill (`pp`, prompt t/s) is compute-bound and runs
  in large batches: hundreds to thousands of t/s on the GPU, far less for
  weights left in system RAM. Decode (`tg`, generation t/s) produces one token
  at a time and is bound by memory bandwidth: every active weight is read per
  token, so experts or layers on the CPU (DDR4) dominate it. Tune `-ub`/`-b`
  and flash attention for prefill; tune placement (`-ngl`, `-ncmoe`, `-ot`)
  for decode.
- **Agentic sessions are prefill-heavy.** OpenCode resends the growing
  conversation each turn. A high `cached` share means llama-server reused its
  prompt cache and only the new tail was processed; a low share (or a big
  jump in `input` with low `cached`) means the cache was invalidated, for
  instance by a model swap, an edited system prompt or a second client. Long
  wall-clock durations with modest output usually point at prefill.
- **Session speeds vary with context.** Each request's rate depends on how
  full the context is, so the median is the steadier figure and the mean
  shows outliers. Use llm-bench's `-d DEPTH` (for example `-d 0,16384,65536`)
  to see how speed falls as context grows, and compare like with like.
- **VRAM contention.** The desktop (Brave, Zed, Hyprland) keeps a few hundred
  MiB of VRAM. A loaded llama-swap model takes most of the rest, which is why
  llm-bench refuses then. If a bench is much slower than a previous run with
  the same flags, check peak VRAM and `nvidia-smi` for another GPU user;
  `--fit` and `-fitt` shrink GPU layers to fit what is free, so contention
  shows up as lower speed rather than a failure.
- **Thermals.** A falling mean SM clock with a high peak temperature or power
  near the limit means the card throttled; compare runs at similar
  temperatures, or add `--delay` between tests.
- **Benchmarks vs sessions.** llm-bench uses synthetic prompts at a fixed
  depth with one request at a time; sessions measure real prompts through
  the whole stack. Use the bench to choose flags, then confirm with a
  session doing the same kind of work (`compare` before and after).

## Where results live

Under `${XDG_STATE_HOME:-~/.local/state}/local-llm/`:

| Path | Contents |
|------|----------|
| `sessions/<id>.json` | Marker (start/stop time and boundary ids), every activity row in the window, summary |
| `sessions/<id>.txt` | The printed report |
| `sessions/active.json` | Pointer to the open session |
| `bench/<timestamp>-<model>.json` | Flags, full command, llama.cpp build, raw llama-bench results, sensor summary and samples |
| `bench/<timestamp>-<model>.txt` | The printed report |

llama-swap keeps its activity log in memory (`metricsMaxInMemory = 20000`
rows in local-llm.nix; its web UI's Activity page shows the same rows). A
restart empties it: `just llama-start` and `llama-auto` restart the service
and `llama-stop` stops it outright, so run
`just llm-session report` before switching models mid-session: every report
saves the rows it has seen, and later reports add to them rather than
replace them. While llama-swap is stopped, `report` and `stop` still work
from those saved rows and say so; a session closed that way is marked in
its saved record and report. An on-disk log (`store.path`)
would survive restarts, but nixpkgs validates the config with
`llama-swap -validate` in the build sandbox, which rejects a store directory
it cannot write.

## How sessions are bounded

llama-swap timestamps rows to the whole second. `start` records the time and
the newest row id; a row counts if it is from a later second, or from the
same second with a higher id. `stop` does the same at the end. A row from a
later second always counts, so rows logged after a llama-swap restart mid-session
(which renumbers rows from 1) still count. A closed
session's report is built from its saved rows, not from llama-swap.

## Tests

```bash
cd scripts && python3 -m unittest tests.test_local_llm_stats
```

They also run in the package's `checkPhase` (synthetic activity pages:
pagination, per-model aggregation, `-1` and failed-request handling,
medians, empty windows, boundary timestamps and reports while llama-swap is
stopped; flag defaults including `-fitc`, served-flag translation and the
loaded-model refusal).
