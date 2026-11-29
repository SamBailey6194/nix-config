{ lib, osConfig ? null, ... }:

# Blender Lab's MCP add-on, installed and enabled for the Blender that
# modules/software/creative.nix installs (found through the blender-mcp
# package; nothing here on hosts without it). The coding agents' MCP server is
# registered by mcp-servers.nix; this is the half that runs inside Blender.
#
# The add-on (from the same pinned source as the server, pkgs/blender-mcp.nix)
# is linked read-only into Blender's user extension repository, as
# bl_ext.user_default.mcp, and a startup script enables it. Startup scripts
# register before extensions load, so the script waits for load_post (after
# extensions, before --python and --command run; timers never fire in
# --background). Enabling it with default_set records it in the preferences,
# which the add-on's register() reads.
#
# Online access. The add-on refuses to start its bridge unless Blender's
# "Allow Online Access" is on (Preferences > System > Network), even though
# the bridge only listens on localhost:9876. The script turns it on, which also
# lets Blender check extensions.blender.org for updates. It is left alone when
# Blender was started with --offline-mode or --online-mode. To keep Blender
# offline, set allowOnline to false below: the script then turns online access
# off at each start (undoing an earlier generation's saved preference), and
# `blender --online-mode` starts the bridge for one session.
#
# The bridge has no authentication: while Blender runs, any process of yours
# (or another local user's) that connects to localhost:9876 can run Python in
# it. That is upstream's design; disable the add-on in Preferences, or turn off
# its Auto Start preference, when you do not want it listening.
#
# With the add-on enabled:
#   - GUI: the bridge starts by itself a second after Blender opens (the
#     add-on's own Auto Start preference); the agents' blender server talks to it.
#   - Headless: `blender --background file.blend --command blender_mcp` serves
#     the bridge without a window (requests must complete synchronously there).
#   - The agents' *_for_cli tools need neither: they run their own
#     `blender --background` for each call.
let
  blenderMcp = import ./blender-mcp-package.nix { inherit lib osConfig; };
  allowOnline = true;
in
lib.mkIf (blenderMcp != null) (
  let
    # Blender's per-version config directory, e.g. 5.2.
    series = lib.versions.majorMinor blenderMcp.blender.version;
  in
  {
    xdg.configFile."blender/${series}/extensions/user_default/mcp".source = blenderMcp.addon;

    xdg.configFile."blender/${series}/scripts/startup/hm_enable_mcp.py".text = ''
      # Managed by Home Manager (home/modules/blender.nix): enables the
      # Blender Lab MCP add-on once extensions have loaded.
      import bpy

      _MODULE = "bl_ext.user_default.mcp"
      _ALLOW_ONLINE = ${if allowOnline then "True" else "False"}


      def _ensure_mcp():
          import addon_utils

          if not bpy.app.online_access_override:
              system = bpy.context.preferences.system
              if system.use_online_access != _ALLOW_ONLINE:
                  system.use_online_access = _ALLOW_ONLINE
          if not addon_utils.check(_MODULE)[1]:
              addon_utils.enable(_MODULE, default_set=True, persistent=True)


      @bpy.app.handlers.persistent
      def _on_load_post(*_args):
          _ensure_mcp()


      def register():
          if _on_load_post not in bpy.app.handlers.load_post:
              bpy.app.handlers.load_post.append(_on_load_post)


      def unregister():
          if _on_load_post in bpy.app.handlers.load_post:
              bpy.app.handlers.load_post.remove(_on_load_post)
    '';
  }
)
