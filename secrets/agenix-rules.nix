# agenix CLI rules entry point. agenix looks for agenix-rules.nix (here and in
# parent directories) before the deprecated automatic discovery of secrets.nix,
# so running `agenix` from secrets/ no longer prints the RULES deprecation
# warning. The recipients themselves stay in secrets.nix.
import ./secrets.nix
