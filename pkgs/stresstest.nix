{ writeShellApplication, stress-ng, s-tui, glmark2, vkmark, lm_sensors, nvtop
, tmux, coreutils, gawk, gnugrep, jq, procps }:

# `stresstest`: CPU and GPU stress test with live monitors and a summary of
# temperatures, clocks, throttling and scores. Script: ./stresstest.sh;
# usage: docs/STRESS-TEST.md.
#
# nvidia-smi is deliberately not an input: it has to match the running
# kernel module, so it comes from the host's driver when there is one and
# the script works without it on Intel, AMD and nouveau.
writeShellApplication {
  name = "stresstest";
  runtimeInputs = [
    stress-ng s-tui glmark2 vkmark lm_sensors nvtop
    tmux coreutils gawk gnugrep jq procps
  ];
  text = builtins.readFile ./stresstest.sh;
}
