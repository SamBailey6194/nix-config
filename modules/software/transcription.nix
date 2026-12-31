{ config, lib, pkgs, ... }:

let
  # On the GPU where meeting-notes already compiles CTranslate2 for it (the same
  # build is reused); elsewhere nixpkgs' cached CPU-only one.
  cudaCapabilities = lib.optionals config.software.meetingNotes.enable
    config.software.meetingNotes.cudaCapabilities;
  whisperflow = pkgs.callPackage ../../pkgs/whisperflow.nix (
    lib.optionalAttrs (cudaCapabilities != [ ]) {
      cudaSupport = true;
      python3Packages =
        (import ../../pkgs/ctranslate2-cuda.nix { inherit lib pkgs cudaCapabilities; }).python.pkgs;
    }
  );
  contained = name: executable: pkgs.writeShellScriptBin name ''
    exec /run/current-system/sw/bin/resource-run ${executable} "$@"
  '';
in
{
  # software.meetingNotes options; enabled per host (CUDA build, device names)
  imports = [ ./meeting-notes.nix ];

  # Imported by the shared desktop module, so stages 2-6 on every device get
  # both tools, while minimal installation images avoid the Python/Qt closure.
  # Hosts can opt out with software.heavyMediaTools.enable (media-jobs.nix).
  environment.systemPackages = lib.optionals config.software.heavyMediaTools.enable [
    # The standard nixpkgs package is CPU-only. A later --device argument can
    # override this when substituting a CUDA-enabled package.
    (contained "whisperx" "${pkgs.whisperx}/bin/whisperx --device cpu --compute_type int8 --batch_size 4")
    (contained "whisperflow" "${whisperflow}/bin/whisperflow")
    (contained "whisper-flow" "${whisperflow}/bin/whisperflow")
    (pkgs.makeDesktopItem {
      name = "whisper-flow";
      desktopName = "Whisper Flow";
      comment = "Local speech-to-text dictation";
      exec = "/run/current-system/sw/bin/whisperflow";
      icon = "audio-input-microphone";
      categories = [ "Utility" "Audio" "Accessibility" ];
      terminal = false;
    })
  ];
}
