{ lib, pkgs, cudaCapabilities }:

# Python with a CTranslate2 compiled for CUDA, for faster-whisper. One build
# shared by meeting-notes and WhisperFlow: with the same cudaCapabilities both
# get the same derivation, so the GPU kernels are compiled once.
#
# CUDA architectures are per package, as in modules/software/local-llm.nix:
# only this CTranslate2's view of the CUDA package set changes, so nvcc,
# cudart, cuBLAS and cuDNN stay the cached default derivations.

let
  dropDot = lib.replaceStrings [ "." ] [ "" ];
  # SASS for each listed GPU, plus PTX for the newest so a later card can JIT it
  gencode =
    map (c: "-gencode=arch=compute_${dropDot c},code=sm_${dropDot c}") cudaCapabilities
    ++ [ "-gencode=arch=compute_${dropDot (lib.last cudaCapabilities)},code=compute_${dropDot (lib.last cudaCapabilities)}" ];

  cudaPackages = pkgs.cudaPackages.overrideScope (
    _: prev: {
      flags = prev.flags // { inherit gencode; };
    }
  );

  ctranslate2-cpp = pkgs.ctranslate2.override {
    withCUDA = true;
    withCuDNN = true;
    inherit cudaPackages;
  };

  python = pkgs.python3.override {
    self = python;
    packageOverrides = _: super: {
      ctranslate2 = super.ctranslate2.override { inherit ctranslate2-cpp; };
    };
  };
in
{
  inherit python ctranslate2-cpp;
}
