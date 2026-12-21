# opengrep — open-source static analysis (SAST) engine, community fork of Semgrep.
#
# opengrep is NOT packaged in nixpkgs (re-verified 2026-12-21 against
# nixos-unstable 23bf3288: no `opengrep` attribute). Upstream's own flake.nix is
# a developer dev-shell, not a user-package builder, so we wrap the prebuilt
# release binary instead.
#
# Since v2.0.0 opengrep has no Python layer, so the old `opengrep_manylinux_x86`
# PyInstaller asset is gone. The `opengrep_linux_x86` asset used here is a single
# statically linked ELF (no .interp, no .dynamic, no needed libraries), so it
# needs no autoPatchelfHook or wrapper: it is installed as is. Verified on this
# NixOS host (v2.2.0): `opengrep --version` and `opengrep scan -e ... --lang
# python` run and report findings correctly.
#
# To bump: change `version` and `hash`. Get the new hash with:
#   nix store prefetch-file \
#     https://github.com/opengrep/opengrep/releases/download/v<VERSION>/opengrep_linux_x86
{
  lib,
  stdenv,
  fetchurl,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "opengrep";
  version = "2.2.0";

  src = fetchurl {
    url = "https://github.com/opengrep/opengrep/releases/download/v${finalAttrs.version}/opengrep_linux_x86";
    hash = "sha256-xcTqoSX7hjSBB+kPrt7k+4381psC7t49A1p915jnOnQ=";
  };

  dontUnpack = true;
  # Static binary: nothing to patch, and stripping could damage it.
  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/opengrep"
    runHook postInstall
  '';

  # Static binary with no runtime dependencies, so a version check in the
  # sandbox is safe and catches a wrong or broken download at build time.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/opengrep" --version | grep -F "${finalAttrs.version}"
    runHook postInstallCheck
  '';

  meta = {
    description = "Open-source static analysis (SAST) engine, community fork of Semgrep";
    homepage = "https://github.com/opengrep/opengrep";
    changelog = "https://github.com/opengrep/opengrep/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.lgpl21Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "opengrep";
  };
})
