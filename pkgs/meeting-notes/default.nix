{ lib, pkgs, makeWrapper, runCommand, ffmpeg, pipewire, addDriverRunpath
, cudaCapabilities ? [ ]
, settings ? { }
}:

# meeting-notes: two-track meeting capture -> GPU transcription -> CPU speaker
# labelling of the remote track -> confirmed names -> LLM notes.
#
# Two Python environments, kept apart on purpose:
#   asrPython      faster-whisper on a CUDA CTranslate2. No Torch on this path,
#                  so only CTranslate2 is compiled for the GPU.
#   diarisePython  nixpkgs' CPU-only WhisperX, used for its Pyannote speaker
#                  labelling alone. Switching Torch to CUDA wheels would drag
#                  torchaudio and every Torch dependant into rebuilds that break
#                  on most nixpkgs updates.
#
# The CUDA CTranslate2 is shared with WhisperFlow: ../ctranslate2-cuda.nix.
#
# An empty `cudaCapabilities` (laptop-intel) builds nothing: faster-whisper
# uses nixpkgs' CPU CTranslate2 from the binary cache, in INT8.

let
  cuda = import ../ctranslate2-cuda.nix { inherit lib pkgs cudaCapabilities; };
  inherit (cuda) python ctranslate2-cpp;

  withCuda = cudaCapabilities != [ ];
  asrPython = (if withCuda then python else pkgs.python3).withPackages (ps: [ ps.faster-whisper ]);
  diarisePython = pkgs.python3.withPackages (ps: [ ps.whisperx ]);

  settingsFile = pkgs.writeText "meeting-notes-settings.json" (builtins.toJSON settings);
in
runCommand "meeting-notes"
  {
    nativeBuildInputs = [ makeWrapper ];
    passthru = { inherit asrPython diarisePython ctranslate2-cpp; };
    meta = {
      description = "Record, transcribe, label and summarise meetings locally";
      mainProgram = "meeting-notes";
    };
  }
  ''
    mkdir -p $out/share/meeting-notes $out/bin
    cp ${./meeting_notes.py} $out/share/meeting-notes/meeting_notes.py
    cp ${./transcribe.py} $out/share/meeting-notes/transcribe.py
    cp ${./diarise.py} $out/share/meeting-notes/diarise.py

    makeWrapper ${pkgs.python3}/bin/python3 $out/bin/meeting-notes \
      --add-flags "-I $out/share/meeting-notes/meeting_notes.py" \
      --set MEETING_NOTES_SETTINGS ${settingsFile} \
      --set MEETING_NOTES_SHARE $out/share/meeting-notes \
      --set MEETING_NOTES_ASR_PYTHON ${asrPython}/bin/python3 \
      --set MEETING_NOTES_DIARISE_PYTHON ${diarisePython}/bin/python3 \
      ${lib.optionalString withCuda "--set MEETING_NOTES_DRIVER_LIB ${addDriverRunpath.driverLink}/lib"} \
      --prefix PATH : ${lib.makeBinPath [ ffmpeg pipewire pkgs.wireplumber pkgs.systemd pkgs.alsa-utils ]}
  ''
