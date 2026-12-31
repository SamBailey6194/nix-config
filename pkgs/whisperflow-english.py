"""Translate WhisperFlow's German interface into English at build time.

Usage: whisperflow-english.py PACKAGE_DIR

Upstream hard-codes its text and has no interface language setting. Whole
string literals are replaced by exact match, so code, docstrings and comments
are untouched. The build fails when an entry below no longer matches anything
or German text is left over, so an upstream update cannot half-translate.
"""
import ast
import pathlib
import re
import sys

T = {
    # app.py, state.py, ui/tray.py, ui/overlay.py
    "Hotkeys konnten nicht gestartet werden": "Could not start hotkeys",
    "Keine globalen Hotkeys verfuegbar": "No global hotkeys available",
    "Hinweis": "Note",
    "[BEREIT] Whisper Flow {} gestartet": "[READY] Whisper Flow {} started",
    "         Trigger: {} (gedrueckt halten zum Diktieren)": "         Trigger: {} (hold to dictate)",
    "Lade Modell...": "Loading model...",
    "Bereit ({})": "Ready ({})",
    "Bereit": "Ready",
    "{} - Taste gedrueckt halten zum Diktieren": "{} - hold the key to dictate",
    "Modell laden fehlgeschlagen": "Could not load model",
    "[WARNUNG] Modell wird noch geladen...": "[WARNING] Model is still loading...",
    "Audio-Fehler": "Audio error",
    "Aufnahme fehlgeschlagen: {}": "Recording failed: {}",
    "Mikrofon/Audiogeraet pruefen.": "Check the microphone/audio device.",
    "[AUFNAHME] Spreche jetzt...": "[RECORDING] Speak now...",
    "[LEER] Keine Audiodaten aufgenommen": "[EMPTY] No audio recorded",
    "[FEHLER] Transkription fehlgeschlagen: {}": "[ERROR] Transcription failed: {}",
    "Transkription fehlgeschlagen: {}": "Transcription failed: {}",
    "Details im Terminal. Backend/Modell in den Einstellungen pruefen.": "Details in the terminal. Check the backend/model in Settings.",
    "[LEER] Keine Sprache erkannt": "[EMPTY] No speech detected",
    "Fehler": "Error",
    "Live-Transkription": "Live transcription",
    "Einfuegen": "Paste",
    "Unbekannter Fehler": "Unknown error",
    "\nLoesung: {}": "\nFix: {}",
    "Batch-Modus (Transkription nach Aufnahme-Ende)": "Batch mode (transcribes after recording ends)",
    "Modus": "Mode",
    "[HOTKEYS] Trigger-Update fehlgeschlagen: {}": "[HOTKEYS] Trigger update failed: {}",
    "Einstellungen": "Settings",
    "Einstellungen gespeichert": "Settings saved",
    "Lade Modell neu...": "Reloading model...",
    "\nBeende Whisper Flow...": "\nQuitting Whisper Flow...",
    "Whisper Flow laeuft bereits.": "Whisper Flow is already running.",
    "Aufnahme": "Recording",
    "Verarbeite...": "Processing...",
    "Verarbeite…": "Processing…",
    "Pausiert": "Paused",
    "Sprich jetzt…": "Speak now…",
    "Pausieren": "Pause",
    "Fortsetzen": "Resume",
    "Verlauf && Korrekturen...": "History && corrections...",
    "Einstellungen...": "Settings...",
    "Beenden": "Quit",
    "Fehler: {}": "Error: {}",
    "Modus: Batch (am Ende)": "Mode: batch (at the end)",
    "Modus: Live-Transkription": "Mode: live transcription",
    "  (wechseln)": "  (switch)",
    # audio, autostart, config, dictionary, history, stats
    "[INFO] 16 kHz nicht unterstuetzt, nehme mit {} Hz auf": "[INFO] 16 kHz not supported, recording at {} Hz",
    "Aufnahme konnte nicht gestartet werden: {}": "Could not start recording: {}",
    "Mikrofon angeschlossen und in den Systemeinstellungen erlaubt? Anderes Eingabegeraet in den Einstellungen waehlen.": "Is the microphone connected and allowed in the system settings? Choose another input device in Settings.",
    "Unbekannt": "Unknown",
    "[WARNUNG] Audiogeraete konnten nicht ermittelt werden: {}": "[WARNING] Could not list audio devices: {}",
    "[WARNUNG] Eingabegeraet '{}' nicht gefunden, verwende Standard": "[WARNING] Input device '{}' not found, using the default",
    "[AUTOSTART] Fehler: {}": "[AUTOSTART] Error: {}",
    "Warnung: Konnte Konfiguration nicht laden: {}": "Warning: could not load the configuration: {}",
    "[INFO] Config migriert: trigger_key='{}' -> trigger_keys={}": "[INFO] Config migrated: trigger_key='{}' -> trigger_keys={}",
    "Fehler: Konnte Konfiguration nicht speichern: {}": "Error: could not save the configuration: {}",
    "[WOERTERBUCH] Konnte nicht geladen werden: {}": "[DICTIONARY] Could not be loaded: {}",
    "[WOERTERBUCH] Konnte nicht gespeichert werden: {}": "[DICTIONARY] Could not be saved: {}",
    "[WOERTERBUCH] Gelernt: '{}' -> '{}'": "[DICTIONARY] Learned: '{}' -> '{}'",
    "[VERLAUF] Konnte nicht geladen werden: {}": "[HISTORY] Could not be loaded: {}",
    "[VERLAUF] Konnte nicht gespeichert werden: {}": "[HISTORY] Could not be saved: {}",
    "[STATISTIK] Konnte nicht geladen werden: {}": "[STATISTICS] Could not be loaded: {}",
    "[STATISTIK] Konnte nicht gespeichert werden: {}": "[STATISTICS] Could not be saved: {}",
    "≈ {:.0f} Min gespart · {} Wörter": "≈ {:.0f} min saved · {} words",
    # hardware.py
    "{} Kerne": "{} cores",
    "Keine nutzbare GPU erkannt - CPU mit {} ({} Kerne, {:.0f} GB RAM)": "No usable GPU found - CPU with {} ({} cores, {:.0f} GB RAM)",
    "Apple Silicon erkannt - whisper.cpp mit Metal ({:.0f} GB RAM)": "Apple Silicon found - whisper.cpp with Metal ({:.0f} GB RAM)",
    "NVIDIA-GPU erkannt ({}) - faster-whisper mit CUDA": "NVIDIA GPU found ({}) - faster-whisper with CUDA",
    "NVIDIA-GPU erkannt, faster-whisper fehlt - openai-whisper mit CUDA": "NVIDIA GPU found, faster-whisper missing - openai-whisper with CUDA",
    "AMD-GPU mit ROCm erkannt - openai-whisper (PyTorch/ROCm)": "AMD GPU with ROCm found - openai-whisper (PyTorch/ROCm)",
    "{}-GPU mit Vulkan erkannt - whisper.cpp": "{} GPU with Vulkan found - whisper.cpp",
    "[HARDWARE] Empfehlung: {} / {} / {} / {} ({})": "[HARDWARE] Recommended: {} / {} / {} / {} ({})",
    # hotkeys
    "Alt Links": "Left Alt",
    "Alt Rechts": "Right Alt",
    "Strg Links": "Left Ctrl",
    "Strg Rechts": "Right Ctrl",
    "Super Links": "Left Super",
    "Super Rechts": "Right Super",
    "Shift Links": "Left Shift",
    "Shift Rechts": "Right Shift",
    "Leertaste": "Space",
    "Druck": "Print Screen",
    "Einfg": "Insert",
    "Entf": "Delete",
    "Pos1": "Home",
    "Ende": "End",
    "Bild hoch": "Page Up",
    "Bild runter": "Page Down",
    "Menü": "Menu",
    "Taste (VK {})": "Key (VK {})",
    "Taste (ev {})": "Key (ev {})",
    "Taste '{}'": "Key '{}'",
    "Maus Links": "Left mouse button",
    "Maus Rechts": "Right mouse button",
    "Maus Mitte": "Middle mouse button",
    "Maus Seitentaste {}": "Mouse side button {}",
    "Maus {}": "Mouse {}",
    "Alt + Leertaste": "Alt + Space",
    "Fuer globale Hotkeys unter Wayland: sudo usermod -aG input $USER  und neu anmelden. Alternativ in den Einstellungen hotkey_backend=pynput setzen (nur X11).": "For global hotkeys on Wayland: add your user to the 'input' group and log in again. Or set hotkey_backend=pynput in the config (X11 only).",
    "Keine Eingabegeraete lesbar (/dev/input).": "No readable input devices (/dev/input).",
    "[HOTKEYS] VK-Code {} ist unter evdev nicht abbildbar - Trigger in den Einstellungen neu erfassen.": "[HOTKEYS] VK code {} has no evdev equivalent - capture the trigger again in Settings.",
    "[HOTKEYS] Taste '{}' unter evdev unbekannt.": "[HOTKEYS] Key '{}' is unknown to evdev.",
    "[HOTKEYS] Trigger '{}' unlesbar: {}": "[HOTKEYS] Trigger '{}' unreadable: {}",
    "[HOTKEYS] evdev: keine Geraete lesbar": "[HOTKEYS] evdev: no readable devices",
    "evdev ist nicht installiert.": "evdev is not installed.",
    "Installieren mit: pip install evdev (Linux)": "Install with: pip install evdev (Linux)",
    "Wayland erkannt, aber python-evdev fehlt - Hotkeys laufen ueber X11/XWayland und reagieren evtl. nicht in allen Fenstern. Fix: pip install evdev und Nutzer zur Gruppe 'input' hinzufuegen.": "Wayland found but python-evdev is missing - hotkeys run through X11/XWayland and may not work in every window. Fix: pip install evdev and add your user to the 'input' group.",
    "[HOTKEYS] Trigger '{}' ist ein evdev-Code und wird vom pynput-Backend ignoriert (Trigger neu erfassen).": "[HOTKEYS] Trigger '{}' is an evdev code, which the pynput backend ignores (capture the trigger again).",
    "[HOTKEYS] Unbekannte Taste: {}": "[HOTKEYS] Unknown key: {}",
    "[HOTKEYS] Unbekannte Maustaste: {}": "[HOTKEYS] Unknown mouse button: {}",
    # inject
    "Fuer automatisches Einfuegen unter Wayland: sudo apt install wl-clipboard wtype  (GNOME: ydotool + aktivierter ydotoold-Dienst)": "For automatic pasting on Wayland, install wl-clipboard and wtype (GNOME: ydotool and a running ydotoold service)",
    "Zwischenablage konnte nicht gesetzt werden (wl-copy fehlt?). ": "Could not set the clipboard (is wl-copy missing?). ",
    "Text liegt in der Zwischenablage - mit Strg+V einfuegen. ": "The text is on the clipboard - paste it with Ctrl+V. ",
    "Installieren mit: sudo apt install xclip xdotool (bzw. dnf/pacman)": "Install xclip and xdotool with your package manager",
    "xclip fehlt - Text konnte nicht eingefuegt werden. ": "xclip is missing - could not paste the text. ",
    "Zwischenablage konnte nicht gesetzt werden. ": "Could not set the clipboard. ",
    "Automatisches Einfuegen fehlgeschlagen ({}). Text liegt in der Zwischenablage - mit Strg+V einfuegen.": "Automatic pasting failed ({}). The text is on the clipboard - paste it with Ctrl+V.",
    "xdotool fehlt - Text liegt in der Zwischenablage, mit Strg+V einfuegen. ": "xdotool is missing - the text is on the clipboard, paste it with Ctrl+V. ",
    "Automatisches Einfuegen braucht eine Berechtigung: Systemeinstellungen > Datenschutz & Sicherheit > Bedienungshilfen > Whisper Flow (bzw. Terminal) erlauben. Text liegt in der Zwischenablage - mit Cmd+V einfuegen.": "Automatic pasting needs permission: System Settings > Privacy & Security > Accessibility > allow Whisper Flow (or Terminal). The text is on the clipboard - paste it with Cmd+V.",
    "Zwischenablage konnte nicht gesetzt werden (pbcopy).": "Could not set the clipboard (pbcopy).",
    "Einfuegen fehlgeschlagen ({}). {}": "Pasting failed ({}). {}",
    "Zwischenablage konnte nicht gesetzt werden.": "Could not set the clipboard.",
    "Einfuegen fehlgeschlagen ({}). Text liegt in der Zwischenablage - mit Strg+V einfuegen.": "Pasting failed ({}). The text is on the clipboard - paste it with Ctrl+V.",
    # transcribe
    "faster-whisper ist nicht installiert: {}": "faster-whisper is not installed: {}",
    "Installieren mit: pip install faster-whisper": "Install with: pip install faster-whisper",
    "Unbekanntes Backend '{}'": "Unknown backend '{}'",
    "Gueltige Backends: faster-whisper, whisper-cpp, openai-whisper": "Valid backends: faster-whisper, whisper-cpp, openai-whisper",
    "openai-whisper ist nicht installiert: {}": "openai-whisper is not installed: {}",
    "Installieren mit: pip install openai-whisper  (AMD: pip install torch --index-url https://download.pytorch.org/whl/rocm6.2)": "Install with: pip install openai-whisper  (AMD: pip install torch --index-url https://download.pytorch.org/whl/rocm6.2)",
    "PyTorch ist fuer die angeforderte GPU nicht verfuegbar: {}": "PyTorch is not available for the requested GPU: {}",
    "Eine CUDA- oder ROCm-faehige PyTorch-Version installieren; fuer AMD: pip install torch --index-url https://download.pytorch.org/whl/rocm6.2": "Install a PyTorch build with CUDA or ROCm; for AMD: pip install torch --index-url https://download.pytorch.org/whl/rocm6.2",
    "Die angeforderte GPU ist in PyTorch nicht verfuegbar.": "The requested GPU is not available in PyTorch.",
    "CUDA-/ROCm-Treiber und die passende PyTorch-Version pruefen; alternativ in den Einstellungen CPU waehlen.": "Check the CUDA/ROCm driver and matching PyTorch version, or choose CPU in Settings.",
    "nicht geladen": "not loaded",
    "[MODELL] Lade '{}' auf {} ({}) [{}]...": "[MODEL] Loading '{}' on {} ({}) [{}]...",
    "[MODELL] Geladen in {:.1f}s ({})": "[MODEL] Loaded in {:.1f}s ({})",
    "'{}' auf {} nicht verfuegbar - Fallback auf {} ({})": "'{}' not available on {} - falling back to {} ({})",
    "[MODELL] {} - {}": "[MODEL] {} - {}",
    "Modell laden fehlgeschlagen ({} auf {}): {}": "Could not load model ({} on {}): {}",
    "[MODELL] {}": "[MODEL] {}",
    "Kein Backend verfuegbar": "No backend available",
    "Installation pruefen: pip install faster-whisper": "Check the installation: pip install faster-whisper",
    "NVIDIA-Treiber pruefen (nvidia-smi). CUDA-Bibliotheken kommen per pip; ggf. run.sh verwenden, das LD_LIBRARY_PATH setzt.": "Check the NVIDIA driver (nvidia-smi) and that the CUDA libraries are installed.",
    "Modell-Download fehlgeschlagen - Internetverbindung pruefen (nur beim ersten Mal noetig).": "Model download failed - check the internet connection (only needed the first time).",
    "Zu wenig Speicher - kleineres Modell in den Einstellungen waehlen.": "Not enough memory - choose a smaller model in Settings.",
    "Kleineres Modell oder anderes Backend in den Einstellungen versuchen.": "Try a smaller model or another backend in Settings.",
    "[MODELL] Warmup abgeschlossen": "[MODEL] Warm-up finished",
    "Modell ist noch nicht geladen": "The model has not loaded yet",
    "Modell/Backend in den Einstellungen pruefen.": "Check the model/backend in Settings.",
    "[STREAMING] Unerwarteter Fehler: {}": "[STREAMING] Unexpected error: {}",
    "Live-Transkription abgebrochen: {}": "Live transcription stopped: {}",
    "Batch-Modus in den Einstellungen als Ausweich-Option nutzen.": "Use batch mode in Settings as a fallback.",
    "pywhispercpp ist nicht installiert: {}": "pywhispercpp is not installed: {}",
    "Installieren mit: pip install pywhispercpp  (fuer Vulkan: GGML_VULKAN=1 pip install pywhispercpp --no-binary pywhispercpp)": "Install with: pip install pywhispercpp  (for Vulkan: GGML_VULKAN=1 pip install pywhispercpp --no-binary pywhispercpp)",
    # ui/history.py
    "Diktat korrigieren": "Correct dictation",
    "Original (transkribiert):": "Original (transcribed):",
    "Korrigierte Fassung:": "Corrected version:",
    "Anwenden speichert die Korrektur, fügt sie an der Cursor-Position ein und kopiert sie in die Zwischenablage. Wiederholte Korrekturen werden automatisch ins Wörterbuch übernommen.": "Apply saves the correction, pastes it at the cursor and copies it to the clipboard. Repeated corrections are added to the dictionary automatically.",
    "Anwenden && einfügen": "Apply && paste",
    "Abbrechen": "Cancel",
    "Whisper Flow - Verlauf": "Whisper Flow - History",
    "Doppelklick auf ein Diktat, um es zu korrigieren. Anwenden speichert, fügt die Korrektur ein und kopiert sie in die Zwischenablage. Wiederholte Korrekturen lernt das Wörterbuch automatisch.": "Double-click a dictation to correct it. Apply saves the correction, pastes it and copies it to the clipboard. The dictionary learns repeated corrections automatically.",
    "Korrigieren...": "Correct...",
    "Erneut einfügen && kopieren": "Paste again && copy",
    "Fügt den Text noch einmal an der Cursor-Position ein und kopiert ihn in die Zwischenablage": "Pastes the text at the cursor again and copies it to the clipboard",
    "Verlauf leeren": "Clear history",
    "Schließen": "Close",
    "%d.%m. %H:%M": "%d/%m %H:%M",
    "Gelernt: {}": "Learned: {}",
    "Wörterbuch": "Dictionary",
    # ui/settings.py
    "Auto (empfohlen)": "Auto (recommended)",
    "Automatisch": "Automatic",
    "Deutsch": "German",
    "Englisch": "English",
    "Französisch": "French",
    "Spanisch": "Spanish",
    "Italienisch": "Italian",
    "Portugiesisch": "Portuguese",
    "Niederländisch": "Dutch",
    "Polnisch": "Polish",
    "Russisch": "Russian",
    "Japanisch": "Japanese",
    "Chinesisch": "Chinese",
    "Trigger erfassen": "Capture trigger",
    "Drücke eine Taste oder Maus-Seitentaste...\n(Esc bricht ab; Maus links/rechts/Mitte werden ignoriert)": "Press a key or mouse side button...\n(Esc cancels; left/right/middle mouse buttons are ignored)",
    "Whisper Flow - Einstellungen": "Whisper Flow - Settings",
    "Allgemein": "General",
    "Steuerung": "Controls",
    "Statistik": "Statistics",
    "Speichern": "Save",
    "Live-Transkription (während des Sprechens)": "Live transcription (while speaking)",
    "Batch (nach Aufnahme-Ende, wie bisher)": "Batch (after recording ends)",
    "Transkription:": "Transcription:",
    "Sprache:": "Language:",
    "Overlay während der Aufnahme anzeigen": "Show the overlay while recording",
    "System-Standard": "System default",
    "Aufnahmegerät:": "Recording device:",
    "Trigger-Tasten (gedrückt halten zum Diktieren)": "Trigger keys (hold to dictate)",
    "Erfassen...": "Capture...",
    "Entfernen": "Remove",
    "Haltezeit bis Aufnahme:": "Hold time before recording:",
    "Doppel-Tipp für freihändiges Diktieren": "Double-tap for hands-free dictation",
    "Nicht verfügbar": "Not available",
    "Kein Hotkey-Backend aktiv.\n": "No hotkey backend is active.\n",
    "Erkannte Hardware": "Detected hardware",
    "Modell:": "Model:",
    "Gerät:": "Device:",
    "Rechentyp:": "Compute type:",
    "Genauigkeit": "Accuracy",
    "Höhere Werte verbessern finale Transkriptionen, benötigen aber mehr Zeit.": "Higher values improve final transcriptions but take longer.",
    "Genauigkeit (Beam):": "Accuracy (beam):",
    "Die Live-Vorschau bleibt für schnelle Rückmeldungen bei Beam 1.": "The live preview stays at beam 1 for quick feedback.",
    "Live-Transkription (Feintuning)": "Live transcription (fine-tuning)",
    "Vorschau-Intervall:": "Preview interval:",
    "Pause bis Segment-Ende:": "Pause that ends a segment:",
    "Backend-/Modell-Änderungen laden das Modell neu (ohne Neustart).": "Backend/model changes reload the model (no restart needed).",
    "Empfehlung: {} · {} · {} · Modell {}\n{}": "Recommended: {} · {} · {} · model {}\n{}",
    "Erkennung fehlgeschlagen: {}": "Detection failed: {}",
    "Wörterbuch in Transkription einspeisen": "Use the dictionary in transcription",
    "Aus Korrekturen lernen, Schwelle:": "Learn from corrections after:",
    "× gleiche Korrektur": "× the same correction",
    "Begriffe (Fachwörter, Namen, Abkürzungen)": "Terms (jargon, names, abbreviations)",
    "Hinzufügen...": "Add...",
    "Korrekturen (falsch → richtig)": "Corrections (wrong → right)",
    "Anzahl": "Count",
    "Falsch": "Wrong",
    "Quelle": "Source",
    "Richtig": "Right",
    "Begriff hinzufügen": "Add term",
    "Fachbegriff / Name / Abkürzung:": "Term / name / abbreviation:",
    "Falsch transkribiert als:": "Wrongly transcribed as:",
    "Korrektur hinzufügen": "Add correction",
    "Soll ersetzt werden durch:": "Replace it with:",
    "Statistik erfassen": "Collect statistics",
    "Angenommene Tippgeschwindigkeit für die Ersparnis-Berechnung": "Typing speed assumed when working out the time saved",
    "Tippgeschwindigkeit (Vergleich):": "Typing speed (comparison):",
    "Statistik zurücksetzen": "Reset statistics",
    "<h3>≈ {:.0f} Minuten gespart</h3><p>{} Wörter in {} Diktaten ({:.1f} Min Sprechzeit)<br>Gemessene Sprechrate: {:.0f} WPM · Vergleichsbasis: {:.0f} WPM tippen</p>": "<h3>≈ {:.0f} minutes saved</h3><p>{} words in {} dictations ({:.1f} min speaking)<br>Measured speaking rate: {:.0f} WPM · compared with typing at {:.0f} WPM</p>",
    "Alle erfassten Werte löschen?": "Delete all collected values?",
    "Bei Systemstart automatisch starten": "Start automatically at login",
}

GERMAN = re.compile(
    r"[äöüßÄÖÜ]|\b(nicht|fuer|ueber|und|oder|mit|wird|konnte|fehlt|pruefen|erkannt"
    r"|Fehler|Einstellungen|Zwischenablage|Modell|Aufnahme|Taste|Sprache)\b"
)


def literals(tree):
    """Every string constant that is not a docstring."""
    docs = {
        id(node.body[0].value)
        for node in ast.walk(tree)
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef))
        and node.body
        and isinstance(node.body[0], ast.Expr)
    }
    return [
        node
        for node in ast.walk(tree)
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in docs
    ]


def main(root):
    used, leftover = set(), []
    for path in sorted(root.rglob("*.py")):
        source = path.read_bytes()
        starts = [0]
        for line in source.splitlines(keepends=True):
            starts.append(starts[-1] + len(line))
        edits = []
        for node in literals(ast.parse(source)):
            if node.value in T:
                used.add(node.value)
                begin = starts[node.lineno - 1] + node.col_offset
                end = starts[node.end_lineno - 1] + node.end_col_offset
                edits.append((begin, end, repr(T[node.value]).encode()))
        for begin, end, text in sorted(edits, reverse=True):
            source = source[:begin] + text + source[end:]
        leftover += [
            f"{path}:{node.lineno}: {node.value!r}"
            for node in literals(ast.parse(source))
            if GERMAN.search(node.value)
        ]
        path.write_bytes(source)
    unused = [f"no longer in the source: {text!r}" for text in T if text not in used]
    if unused or leftover:
        sys.exit("\n".join(["WhisperFlow translation is out of date:", *unused, *leftover]))
    print(f"Translated {len(used)} strings")


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
