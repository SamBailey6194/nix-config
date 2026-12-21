{ lib, stdenvNoCC, python3 }:

# local-llm-stats: `just llm-session` (token use and speed per model through
# llama-swap's activity log) and `just llm-bench` (llama-bench on a catalogue
# model). Installed by modules/software/local-llm.nix next to
# local-llm-control; see docs/LOCAL-LLM-METRICS.md.
#
# Standard library only, so the interpreter is the one runtime dependency.
# nvidia-smi, systemd-run and sudo come from the running system on purpose:
# nvidia-smi must match the loaded kernel driver, and sudo must be the setuid
# wrapper in /run/wrappers rather than a store binary.

stdenvNoCC.mkDerivation {
  pname = "local-llm-stats";
  version = "1.0.0";

  # Only the script and its tests, so unrelated edits under scripts/ do not
  # rebuild it.
  src = lib.fileset.toSource {
    root = ../scripts;
    fileset = lib.fileset.unions [
      ../scripts/local-llm-stats.py
      ../scripts/tests/test_local_llm_stats.py
    ];
  };

  nativeCheckInputs = [ python3 ];

  dontConfigure = true;
  dontBuild = true;

  # The unit tests use synthetic activity rows and a fake llama-swap; nothing
  # touches the network, the GPU or sudo.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest -v tests.test_local_llm_stats
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 local-llm-stats.py "$out/libexec/local-llm-stats.py"
    mkdir -p "$out/bin"
    cat > "$out/bin/local-llm-stats" <<EOF
    #!${stdenvNoCC.shell}
    exec ${python3.interpreter} "$out/libexec/local-llm-stats.py" "\$@"
    EOF
    chmod +x "$out/bin/local-llm-stats"
    runHook postInstall
  '';

  meta = {
    description = "Session token accounting and llama-bench runs for the local llama.cpp models";
    mainProgram = "local-llm-stats";
    platforms = lib.platforms.linux;
  };
}
