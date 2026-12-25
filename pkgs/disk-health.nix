{ lib, stdenvNoCC, python3, smartmontools, btrfs-progs, util-linux, makeWrapper }:

# disk-health: the `just disk-health` summary (modules/storage/disk-health.nix,
# docs/DISK-HEALTH.md). smartctl JSON for every drive, never waking a sleeping
# one, plus btrfs device error counters. Standard library only.

stdenvNoCC.mkDerivation {
  pname = "disk-health";
  version = "1.0.0";

  src = lib.fileset.toSource {
    root = ../scripts;
    fileset = lib.fileset.unions [
      ../scripts/disk-health.py
      ../scripts/tests/test_disk_health.py
    ];
  };

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ python3 ];

  dontConfigure = true;
  dontBuild = true;

  # Synthetic smartctl JSON and btrfs output: no drives, no root.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest -v tests.test_disk_health
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 disk-health.py "$out/libexec/disk-health.py"
    makeWrapper ${python3.interpreter} "$out/bin/disk-health" \
      --add-flags "-I $out/libexec/disk-health.py" \
      --prefix PATH : ${lib.makeBinPath [ smartmontools btrfs-progs util-linux ]}
    runHook postInstall
  '';

  meta = {
    description = "Health summary of every drive: SMART (SATA, NVMe) and btrfs error counters";
    mainProgram = "disk-health";
    platforms = lib.platforms.linux;
  };
}
