# Trust the DDEV mkcert CAs this host trusts (modules/software/ddev-ca.nix:
# its own, plus any extraCertificates from other machines) in the user's NSS
# store, ~/.pki/nssdb. Chromium-based browsers on Linux read that store rather
# than the system bundle, whatever profile they start with: Brave, and the
# Chromium that the Playwright MCP launches with a fresh profile.
#
# Nicknames: this host's own CA is "DDEV mkcert CA (nix-config)" (the name used
# before other machines' CAs could be added, so existing entries carry over);
# another machine's is "DDEV mkcert CA <host> (nix-config)". An entry is
# replaced only when it differs from the configured certificate, and any
# "DDEV mkcert CA ... (nix-config)" entry no longer configured is removed.
# `mkcert -install` adds its own entry ("mkcert development CA ..."), which
# this leaves alone. A failure here only warns: it must not stop the rest of
# the activation.
{ lib, pkgs, osConfig ? { }, ... }:
let
  hostName = osConfig.networking.hostName or "";
  trusted = osConfig.software.ddevCA.trusted or { };
  certutil = "${pkgs.nssTools}/bin/certutil";

  nickFor = host:
    if host == hostName then "DDEV mkcert CA (nix-config)"
    else "DDEV mkcert CA ${host} (nix-config)";

  # DER form, to compare byte for byte with `certutil -L -r`.
  derOf = host: cert: pkgs.runCommand "ddev-ca-${host}.der" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    openssl x509 -in ${cert} -outform DER -out "$out"
  '';

  wanted = lib.mapAttrsToList (host: cert: {
    nick = nickFor host;
    inherit cert;
    der = derOf host cert;
  }) trusted;

  # Shell `case` patterns for the nicknames to keep.
  keepPatterns = lib.concatMapStringsSep "|" (w: lib.escapeShellArg w.nick) wanted;

  ensure = w: let nick = lib.escapeShellArg w.nick; in ''
    if ! ${certutil} -d "sql:$ddevDb" -L -n ${nick} -r 2>/dev/null | cmp -s - ${w.der}; then
      # One delete per entry; DRY_RUN deletes nothing, so stop after one.
      while ddevHas ${nick}; do
        run ${certutil} -d "sql:$ddevDb" -D -n ${nick} || break
        if [ -n "''${DRY_RUN:-}" ]; then break; fi
      done
      run ${certutil} -d "sql:$ddevDb" -A -t "C,," -n ${nick} -i ${w.cert} \
        || warnEcho "ddevCA: could not add "${nick}" to $ddevDb"
    fi
  '';
in
{
  home.activation.ddevCA = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ddevDb="$HOME/.pki/nssdb"
    ddevHas() { ${certutil} -d "sql:$ddevDb" -L -n "$1" >/dev/null 2>&1; }

    ${lib.optionalString (wanted != [ ]) ''
      if [ ! -f "$ddevDb/cert9.db" ]; then
        run mkdir -p "$ddevDb"
        run ${certutil} -d "sql:$ddevDb" -N --empty-password \
          || warnEcho "ddevCA: could not create $ddevDb"
      fi
    ''}

    if [ -f "$ddevDb/cert9.db" ]; then
      # Remove our entries that are no longer configured. `certutil -L` prints
      # "<nickname>  <trust flags>"; the nickname is everything before the
      # trailing flags column.
      ${certutil} -d "sql:$ddevDb" -L 2>/dev/null \
        | sed -n 's/^\(DDEV mkcert CA .*(nix-config)\)[[:space:]]\{1,\}[^[:space:]]\{1,\}[[:space:]]*$/\1/p' \
        | sort -u \
        | while IFS= read -r ddevNick; do
            case "$ddevNick" in
              ${if wanted == [ ] then "''" else keepPatterns}) ;;
              *)
                while ddevHas "$ddevNick"; do
                  run ${certutil} -d "sql:$ddevDb" -D -n "$ddevNick" || break
                  if [ -n "''${DRY_RUN:-}" ]; then break; fi
                done
                ;;
            esac
          done

      ${lib.concatMapStrings ensure wanted}
    fi
  '';
}
