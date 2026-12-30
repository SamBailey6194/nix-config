{ lib, stdenvNoCC, python3, speedtest-go, cfspeedtest, librespeed-cli, makeWrapper }:

# speedtest: the `just speedtest` command (docs/SPEEDTEST.md). Runs any
# combination of the three tools and compares them. Standard library only;
# Linux and macOS.

stdenvNoCC.mkDerivation {
  pname = "speedtest";
  version = "1.0.0";

  src = lib.fileset.toSource {
    root = ../scripts;
    fileset = lib.fileset.unions [
      ../scripts/speedtest.py
      ../scripts/tests/test_speedtest.py
    ];
  };

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ python3 ];

  dontConfigure = true;
  dontBuild = true;

  # Recorded tool output: no network.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest -v tests.test_speedtest
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 speedtest.py "$out/libexec/speedtest.py"
    makeWrapper ${python3.interpreter} "$out/bin/speedtest" \
      --add-flags "-I $out/libexec/speedtest.py" \
      --prefix PATH : ${lib.makeBinPath [ speedtest-go cfspeedtest librespeed-cli ]}
    runHook postInstall
  '';

  meta = {
    description = "Internet speed test with several tools and a comparison";
    mainProgram = "speedtest";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
}
