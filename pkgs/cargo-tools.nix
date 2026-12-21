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
  rust-bindgen,
  rust-bindgen-unwrapped,
  fetchFromGitHub,
  fetchCrate,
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

  bindgen-unwrapped = bump rust-bindgen-unwrapped rec {
    version = "0.73.2";
    src = fetchCrate {
      pname = "bindgen-cli";
      inherit version;
      hash = "sha256-9RAgvrLO0Z2pu89ANmsolZjpNuRkm1jwxtXsNzpGi6w=";
    };
    cargoHash = "sha256-BRHAzgSbBYSJKThws/RcbCqwnNBbdzC7O8hHcdlguPo=";
  };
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
  # packaging) keeps nixpkgs' own maturin.
  maturin = bump maturin rec {
    version = "1.16.0";
    src = fetchFromGitHub {
      owner = "PyO3";
      repo = "maturin";
      tag = "v${version}";
      hash = "sha256-Bqqq+oVivqrpbEXoWRwMQ6slefnPcEGSnLRXy5SIyys=";
    };
    cargoHash = "sha256-Ch2FOMk7KkZrb+iqJeUI0NfHltEI2sXpGkT0m6jnbp0=";
  };

  # The wrapper adds the libc/libc++ include flags; re-wrap the bumped binary.
  rust-bindgen = rust-bindgen.override { rust-bindgen-unwrapped = bindgen-unwrapped; };
}
