{ lib, stdenvNoCC, python3 }:

# local-llm-fetch: the model supply chain for modules/software/local-llm.nix.
# `fetch` (only inside local-llm-fetch@.service) downloads a catalogue model's
# pinned files, hashing as it goes; `verify` re-hashes the cache; `run` is the
# pin check llama-swap and llm-bench start llama-server/llama-bench through;
# `template` extracts a GGUF's chat template for review. See
# docs/LOCAL-LLM.md#model-integrity-and-sandboxing.
#
# Standard library only. Run with -I (isolated mode): no user site-packages,
# no PYTHON* variables, and the script's directory is not on sys.path.
# -u: unbuffered, so progress reaches the journal (and `just llama-fetch`)
# as it happens rather than when the download ends.

stdenvNoCC.mkDerivation {
  pname = "local-llm-fetch";
  version = "1.0.0";

  src = lib.fileset.toSource {
    root = ../scripts;
    fileset = lib.fileset.unions [
      ../scripts/local-llm-fetch.py
      ../scripts/tests/test_local_llm_fetch.py
    ];
  };

  nativeCheckInputs = [ python3 ];

  dontConfigure = true;
  dontBuild = true;

  # Synthetic GGUF headers and a fake urlopen: no network, no cache, no root.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest -v tests.test_local_llm_fetch
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 local-llm-fetch.py "$out/libexec/local-llm-fetch.py"
    mkdir -p "$out/bin"
    cat > "$out/bin/local-llm-fetch" <<EOF
    #!${stdenvNoCC.shell}
    exec ${python3.interpreter} -I -u "$out/libexec/local-llm-fetch.py" "\$@"
    EOF
    chmod +x "$out/bin/local-llm-fetch"
    runHook postInstall
  '';

  meta = {
    description = "Pinned, hash-checked fetching and launch checks for the local llama.cpp models";
    mainProgram = "local-llm-fetch";
    platforms = lib.platforms.linux;
  };
}
