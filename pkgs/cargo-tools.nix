# Cargo subcommands (and maturin) bumped ahead of nixpkgs. Only the source and the vendored
# dependencies change; build inputs, flags, wrappers and meta all come from the
# nixpkgs packages.
#
# To bump one: change its `version`, set `hash` and `cargoHash` to
# lib.fakeHash, and build to get the real hashes. Delete an entry (and use the
# plain nixpkgs attribute in modules/software/development.nix) once nixpkgs
# reaches the same version. Check with:
#   curl -s https://crates.io/api/v1/crates/<crate> | jq -r .crate.max_stable_version
{
  cargo-nextest,
  maturin,
  aws-lc,
  fetchFromGitHub,
  rustPlatform,
}:

let
  # Swap a buildRustPackage derivation onto a new source. cargoDeps has to be
  # rebuilt explicitly: overrideAttrs does not re-run buildRustPackage, so the
  # old vendor directory would otherwise be kept and fail the lockfile check.
  bump =
    pkg:
    {
      version,
      src,
      cargoHash,
      extra ? { },
    }:
    pkg.overrideAttrs (
      old:
      {
        inherit version src;
        cargoDeps = rustPlatform.fetchCargoVendor {
          inherit src;
          name = "${old.pname}-${version}";
          hash = cargoHash;
        };
      }
      // extra
    );
in
{
  cargo-nextest = bump cargo-nextest rec {
    version = "0.9.154";
    src = fetchFromGitHub {
      owner = "nextest-rs";
      repo = "nextest";
      tag = "cargo-nextest-${version}";
      hash = "sha256-D6jHantkfc6/EkpKVA1ityQlitmrKw+Erwgi4UaSG9w=";
    };
    cargoHash = "sha256-4lzcTkyeUUg98hGNuhnWhd7cWodlS3arqliZoDRvRYg=";
  };

  # Only the CLI on PATH. rustPlatform.maturinBuildHook (nixpkgs Python
  # packaging) keeps nixpkgs' own maturin. 1.17 pulls in aws-lc-sys, and
  # nixpkgs' cargo hook sets AWS_LC_SYS_USE_SYSTEM=1, so it needs aws-lc;
  # nixpkgs' 1.16 recipe has no such input.
  maturin = (bump maturin rec {
    version = "1.17.3";
    src = fetchFromGitHub {
      owner = "PyO3";
      repo = "maturin";
      tag = "v${version}";
      hash = "sha256-XIRkztLJB3UC3OpnmvLQRghye6g1Z5VinTDKLL6vT4Y=";
    };
    cargoHash = "sha256-PrOfYWJrePIPGUZjp+ZeXEM2YdjP//VcIgVQSVWsK+A=";
  }).overrideAttrs (old: { buildInputs = (old.buildInputs or [ ]) ++ [ aws-lc ]; });
}
