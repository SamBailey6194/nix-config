# Stress testing

`stresstest` loads the CPU and GPU, shows live monitors while it runs and
prints a summary at the end: peak temperatures, clocks under load, any
throttling, stress-ng's verdict and the glmark2 and vkmark scores. It is on
every host's desktop stage and up (`modules/desktop/hyprland/default.nix`),
packaged in `pkgs/stresstest.nix` with its own pinned copies of stress-ng,
s-tui, glmark2, vkmark, lm_sensors, nvtop and tmux.

## Usage

```bash
just stresstest                    # CPU and GPU together for 10 minutes
just stresstest --cpu              # CPU only: stress-ng --cpu 0 -t 10m
just stresstest --gpu              # GPU only: glmark2, then vkmark
just stresstest --duration 2m      # any mode, shorter or longer (20s, 5m, 1h)
just stresstest --no-tmux          # plain output, no monitor panes
```

`stresstest` works directly as well; `just` only passes the arguments on.

In a terminal the run opens a tmux session: the load and its output on the
left, s-tui (CPU load, clocks, temperatures, power) on the right and nvtop
(GPU load, clocks, temperature, power) below the load. The session closes
itself when the run ends and the summary is printed in the original
terminal. Ctrl+C in the load pane stops early and still prints what was
measured. Detaching from tmux leaves the test running; the command waits
for it so the exit status still means something.

Without a terminal (piped, from a script, in a VM test) the load runs in
the foreground with no panes; run `s-tui` and `nvtop` elsewhere to watch.

Logs for every run (stress-ng, each benchmark, the sampler's readings and
the summary) are kept in `~/.local/state/stresstest/<date-time>/`.

## What each part tests

| Part | Load | What it finds |
|------|------|---------------|
| combined (default) | stress-ng on every CPU while glmark2 and vkmark loop on the GPU | cooling and the PSU at the whole machine's worst case: instability that only shows when both are flat out |
| `--cpu` | `stress-ng --cpu 0 -t 10m`: one worker per CPU, cycling through CPU-heavy methods | CPU cooler, VRMs, overclocks and undervolts; stress-ng checks its own results, so a wrong answer counts as a failure |
| `--gpu` | glmark2 (OpenGL) then vkmark (Vulkan), each a suite of scenes | GPU driver and cooling; a crash or hang under load points at the card, its power or the driver |
| Memtest86+ | RAM, from the boot menu | memory errors: see below |

With `--duration`, the GPU benchmarks shorten every scene so both suites fit
in about 70% of the time, leaving room to start up; without it `--gpu` runs
the full default suites (about 8 minutes). A combined run repeats glmark2
and vkmark until the time is up, so long runs show a score from each pass.

The GPU draws on whatever is there: inside Hyprland a window through
Wayland (`glmark2-wayland`, `vkmark --winsys wayland`); on a bare console
(the rescue USB) full screen through DRM/KMS (`glmark2-drm`, then
`glmark2-gbm`; `vkmark --winsys kms` on each card, then `--winsys display`).
On a console the benchmark takes over the screen, so the monitor panes are
hidden until it finishes; the sampler keeps recording regardless. Nothing in
it is vendor-specific, so it is written to work on Intel, AMD and NVIDIA GPUs
and Intel and AMD CPUs, and `nvidia-smi` is used only when the host's NVIDIA
driver provides it. So far it has only been run on an Intel CPU with an NVIDIA
GPU (devtower-intel) and in a VM; see the ISO section for what is untested.

## Reading the summary

```text
==================== stresstest summary ====================
Mode:              combined (10m), GPU drawing on wayland
CPU peak temp:     88 C
GPU peak temp:     74 C (nvidia-smi, peak 250.1 W)
CPU clock:         all-core average 4599-4600 MHz under load, fastest core 4600 MHz, base 3600 MHz
CPU throttling:    none detected (thermal_throttle counters, clocks vs base 3600 MHz; kernel log clean)
GPU throttling:    none reported by nvidia-smi (reached its power limit: normal at full load)
stress-ng:         PASS: 16 cpu workers passed, 0 failed, 9945331 bogo ops (16575.55 bogo ops/s)
glmark2:           score 3514, 3490 (glmark2-wayland)
vkmark:            score 5068, 5012 (--winsys wayland -p mailbox)
Logs:              /home/sam-desktop/.local/state/stresstest/20261221-090146
Result:            PASS (0)
```

- **CPU peak temp**: hottest coretemp (Intel), k10temp or zenpower (AMD)
  sensor seen, sampled every 2 seconds. Near the CPU's limit (about 100 C
  for most Intel desktop parts, 90-95 C for Ryzen) means the cooler is not
  keeping up, even if nothing throttled yet.
- **GPU peak temp**: from `nvidia-smi` on NVIDIA's driver, and from hwmon
  (amdgpu, radeon, nouveau, i915, xe) otherwise. hwmon reports the hottest
  GPU sensor, which on amdgpu is the junction (hotspot) temperature and so
  runs 10-20 C above the edge figure most tools show.
- **CPU clock**: the all-core average across samples once the load has had
  four seconds to ramp up. A steady figure at or near the all-core boost is
  healthy; a sagging one means heat or power limits.
- **CPU throttling**: Intel's `thermal_throttle` event counters, the
  all-core clock falling below 90% of base, and new thermal messages in the
  kernel log. The kernel log needs `journalctl -k` or `dmesg` to be readable
  as your user; if not, the line says it was not checked.
- **GPU throttling**: NVIDIA's throttle reasons. Thermal or hardware
  slowdowns are the ones to worry about; hitting the power limit is what a
  GPU at full load is meant to do. Other drivers do not report reasons, so
  watch the clocks in nvtop during the run.
- **stress-ng**: its own pass or fail, the number of workers and the
  bogo-ops throughput. Bogo ops are only comparable between runs on the same
  machine, which makes them useful before and after a cooling change.
- **glmark2 / vkmark**: one score per completed pass. In a combined run a
  falling score from one pass to the next is the GPU slowing as it heats up.

The exit status is 0 on a pass, 1 if stress-ng reported a failure or a GPU
benchmark crashed or could not start on any window system, and 130 if the
run was interrupted. Throttling and high temperatures are reported, not
failed on: they need a judgement the script cannot make.

## Memtest86+ (RAM)

RAM is tested from the boot menu, where nothing else is using it: pick
**Memtest86+** in systemd-boot (hold Space while booting if the menu is
hidden). It starts at once; let it complete at least one full pass (several
on 64 GB, which takes hours), and any red error line means a bad module or
unstable memory settings. Press Esc to reboot.
`boot.loader.systemd-boot.memtest86.enable` adds the entry on every host
that boots through systemd-boot. On devtower-intel, which goes straight to
rEFInd, it is the RAM-module icon in rEFInd's tools row
(`bootloader.refind.memtest`); systemd-boot's entry is still there behind
Space at power-on.

## Stress-test and rescue ISO

The same tools boot from USB on any x86_64 PC (Intel or AMD CPU; Intel, AMD
or NVIDIA GPU), with disk and filesystem rescue tools alongside. The image is
`nixosConfigurations.stresstest-iso` (`hosts/stresstest-iso/default.nix`),
console only, and logs in automatically on every VT with a banner listing
what is there (`stick-help` shows it again).

```bash
just build-stresstest-iso    # prints the ISO path, its size and sha256
```

The ISO is about 2.8 GB. Most of that is the two NVIDIA driver branches
(about 1.8 GB unpacked between them), linux-firmware and LLVM for Mesa.

### Boot entries

| Entry | GPUs | Driver |
|-------|------|--------|
| `... stresstest (any GPU, open drivers)` (default) | anything: Intel, AMD, and NVIDIA through nouveau | Mesa (iris, radeonsi, RADV, ANV, NVK), llvmpipe as a fallback |
| `... NVIDIA open (RTX 20, GTX 16, newer)` | Turing and newer: GTX 16, RTX 20/30/40, and RTX 50 (Blackwell), which only the open modules support | proprietary driver, open kernel modules, current production branch |
| `... NVIDIA closed (GTX 900, GTX 10)` | Maxwell, Pascal and Volta (GTX 900, GTX 10, Titan V), which the open modules do not cover | proprietary driver, closed modules, 580 branch (the last to support them) |

The default entry is the safe one and enough for the CPU test and the
rescue tools on any machine. On NVIDIA cards it uses nouveau, whose clocks
and scores say little about the card, so for a real GPU test pick the NVIDIA
entry for the card's generation. Only those entries have `nvidia-smi`, which
gives `stresstest` the GPU temperature, power and throttle reasons. The
Options submenu has the usual NixOS extras (nomodeset, copy to RAM, serial
console) for each entry, and Memtest86+ is in the same menu.

The kernel is the newest nixpkgs has, as long as the locked ZFS builds for
it; otherwise the image falls back to the LTS kernel by itself, so ZFS pools
can always be imported (`sudo zpool import -f`).

### Writing it to a stick

- **Ventoy**: copy the `.iso` onto the Ventoy partition and choose it from
  Ventoy's menu. Normal mode works; if the NixOS menu does not appear, try
  Ventoy's GRUB2 mode.
- **dd** (wipes the stick; check the device with `lsblk` first):

  ```bash
  sudo dd if=result.iso of=/dev/sdX bs=4M status=progress conv=fsync oflag=direct
  ```

**Secure Boot must be off.** NixOS images are not signed. Ventoy's own
Secure Boot support (enrolling its key through MokManager) may get an
unsigned image booting, but that is untested here; turning Secure Boot off
in the firmware is the reliable way.

### On the stick

`stresstest`, `stresstest --cpu` and `stresstest --gpu` work as above; on the
console the GPU benchmarks draw full screen through DRM/KMS. Also there:
`sensors`, `s-tui`, `nvtop`, `memtester`, `lspci`, `lsusb`, `dmidecode`, and
for rescue `cryptsetup` (LUKS), `btrfs`, ZFS, `xfs_repair`, `fsck.ext4`,
`fsck.vfat`, exFAT and NTFS (`ntfs-3g`, `ntfsfix`), `parted`, `gdisk`,
`smartctl`, `nvme`, `hdparm`, `ddrescue`, `testdisk`, `photorec`, `nwipe`,
`rsync`, `git`, `nvim`/`vim` and `curl`. `nmtui` sets up the network and
`sudo` needs no password. The keyboard is UK; `sudo loadkeys us` for US.
Logs go to the stick's RAM-backed home and are lost at power-off; copy
`~/.local/state/stresstest/` somewhere first if they matter.

Super I/O sensor drivers (`nct6775`, `it87`) are probed at boot for fan and
voltage readings; zenpower is left out because it needs k10temp disabled.

### What has been tested

In QEMU/KVM (4 CPUs, 4 GB, virtio-gpu), booting UEFI (OVMF) and legacy BIOS
through the ISO's own menus with the serial-console option:

- All three entries boot to the auto-login shell with no failed units, and
  the two NVIDIA entries put `nvidia-smi` on the PATH (with no NVIDIA card
  in the VM, the driver itself was not exercised).
- `stresstest --cpu --duration 15s` passes, both in tmux and without, with
  "not available" for temperatures (a VM has no sensors).
- `stresstest --gpu --duration 15s` on a real VT: `glmark2-drm` runs full
  screen on llvmpipe and scores; vkmark fails cleanly ("No suitable Vulkan
  physical devices found", lavapipe cannot present through KMS), the summary
  marks vkmark as could-not-start and the exit status is 1.
- The three boot entries are in both the GRUB (UEFI) and isolinux (BIOS)
  menus.

Not tested yet on real hardware: either NVIDIA entry with a card, vkmark
through KMS on a real GPU, AMD and Intel GPUs, AMD CPUs, Ventoy, and booting
from a USB stick.
