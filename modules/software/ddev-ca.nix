# DDEV's local HTTPS CA, trusted per machine.
#
# DDEV signs every project's certificate (*.ddev.site, additional hostnames)
# with one mkcert CA per machine, the one in `mkcert -CAROOT`. Trusting that CA
# once covers every DDEV project on the machine; nothing is per project. Plain
# Docker projects served over http://localhost need none of this.
#
# Each machine has its own CA, so each host trusts its own certificate:
# certs/mkcert/<hostName>.pem, written by `just ddev-ca`. Only the public
# rootCA.pem is committed. rootCA-key.pem never leaves `mkcert -CAROOT`.
#
# A host can also trust another machine's CA (extraCertificates), for that
# machine's DDEV sites reached through an SSH port forward: laptop-intel
# trusts devtower-intel's (docs/LAPTOP-TUNNEL.md, "Dev servers").
#
# The certificates (software.ddevCA.trusted) are used by:
#   - the system bundle (curl, Python, Go, git): below
#   - Gecko browsers, including fresh MCP profiles: browser-policies
#     (Certificates.Install)
#   - Brave, Chromium and Playwright's Chromium: ~/.pki/nssdb, written by
#     home/modules/ddev-ca.nix
{ config, lib, ... }:
let
  cfg = config.software.ddevCA;
  # Git-tracked files only: flake evaluation does not see an untracked PEM.
  hostCert = ../../certs/mkcert + "/${config.networking.hostName}.pem";
in
{
  options.software.ddevCA = {
    certificate = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = if builtins.pathExists hostCert then hostCert else null;
      defaultText = lib.literalExpression ''certs/mkcert/''${networking.hostName}.pem, if present'';
      description = ''
        This machine's mkcert root CA (public certificate only), trusted for
        DDEV's local HTTPS. Null until `just ddev-ca` has written it.
      '';
    };

    extraCertificates = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      example = lib.literalExpression ''{ devtower-intel = ../../certs/mkcert/devtower-intel.pem; }'';
      description = ''
        Other machines' mkcert root CAs (public certificates), keyed by host
        name, trusted the same way as `certificate`: for their DDEV sites
        reached through an SSH port forward.
      '';
    };

    trusted = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      readOnly = true;
      description = ''
        Every CA to trust, keyed by host name: `certificate` (as this host)
        plus `extraCertificates`. Read by browser-policies and
        home/modules/ddev-ca.nix.
      '';
    };
  };

  config = {
    software.ddevCA.trusted =
      lib.optionalAttrs (cfg.certificate != null) { ${config.networking.hostName} = cfg.certificate; }
      // cfg.extraCertificates;

    security.pki.certificateFiles = lib.attrValues cfg.trusted;
  };
}
