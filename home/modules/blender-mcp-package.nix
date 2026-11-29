# The blender-mcp package (pkgs/blender-mcp.nix) from the host's system
# packages, or null. modules/software/creative.nix installs it beside Blender;
# its passthru holds that Blender and the add-on source. osConfig is null (or
# { }) in a standalone Home Manager configuration.
{ lib, osConfig }:
lib.findFirst (p: (p.pname or "") == "blender-mcp") null
  (if osConfig == null then [ ] else osConfig.environment.systemPackages or [ ])
