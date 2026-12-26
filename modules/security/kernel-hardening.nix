# Kernel and network-stack sysctl hardening (security Phase 3B)
#
# A deliberately conservative set: every value here is either already the
# default on a stock kernel/systemd and is pinned so a future default change
# cannot loosen it, or is a tightening that nothing on these machines (Steam
# and Proton, Wine for `cargo xwin test`, DaVinci Resolve, Docker/Podman,
# NVIDIA, llama.cpp and the stress-test tooling, strace) depends on. Imported
# by every NixOS host; off until a host sets security.kernelHardening.enable.
#
# Left out on purpose, with the reason, so nobody "completes" the list later:
#
#   kernel.yama.ptrace_scope = 3   Disables ptrace for everyone, root included,
#                                  until reboot: gdb, `strace -p`, rr, Wine's
#                                  and Electron's crash handlers all break. 1
#                                  (parent-only) is used instead.
#   net.ipv4.conf.*.rp_filter = 1  Strict reverse-path filtering drops the
#                                  asymmetric replies that Mullvad, wg-laptop,
#                                  wg-home, wg-arwyn and Tailscale depend on.
#                                  Reverse-path checking belongs to the NixOS
#                                  firewall (networking.firewall.checkReversePath,
#                                  "loose" via tailscale.nix, done in the mangle
#                                  table), and systemd's 50-default.conf already
#                                  sets the sysctl to 2 (loose). Not touched.
#   net.ipv4.ip_forward and        Owned by the WireGuard modules (Mullvad
#   *.forwarding                   multi-hop), Docker and libvirt. Not touched.
#   net.ipv4.tcp_timestamps = 0    Costs PAWS protection and RTT measurement
#                                  on fast links for a tiny uptime leak that
#                                  modern kernels already randomise per
#                                  connection. Not worth it.
#   *.log_martians = 1             Floods the journal with WireGuard and
#                                  Docker bridge traffic.
#   kernel.perf_event_paranoid,    The kernel already defaults to 2 and
#   user.max_user_namespaces,      io_uring/user namespaces are needed by the
#   kernel.io_uring_disabled       Nix sandbox, rootless Podman, Steam's
#                                  pressure-vessel and Chromium/Electron.
#   lockdown=, module.sig_enforce  Refuse the out-of-tree NVIDIA module.
#   init_on_free=1                 Measurable throughput cost (every free is
#                                  zeroed); init_on_alloc is already the
#                                  nixpkgs kernel default.
#   debugfs=off                    Some GPU monitors (nvtop, amdgpu_top) read
#                                  optional data from debugfs.
#
# Priority: values are set with mkOverride 900, slightly stronger than
# mkDefault (1000) so they win over the NixOS-wide defaults (kptr_restrict 1,
# kexec via security.protectKernelImage), which would otherwise be a
# "defined multiple times" error, because sysctl values merge as unique
# options. Any plain host assignment (priority 100) still wins, so a host that
# needs, say, kptr_restrict = 1 for kernel profiling just sets it.
#
# Every setting takes effect at runtime through systemd-sysctl (60-nixos.conf,
# read after systemd's 50-default.conf), except the boot parameters, which
# need a reboot. None of it can stop the machine booting: an unknown or
# refused key is logged by systemd-sysctl and skipped.

{ config, lib, ... }:

let
  cfg = config.security.kernelHardening;

  # See "Priority" above.
  hardened = lib.mkOverride 900;

  # systemd-sysctl applies glob keys to every matching interface that exists
  # at boot, and its udev rule (99-systemd.rules) re-applies them to each
  # interface added later (WireGuard, Docker veths, tailscale0), so the glob
  # covers all, default and every real interface. The plain all/default keys
  # alone are not enough: for IPv6 accept_redirects and IPv4 send_redirects
  # the per-interface value is what the kernel consults.
  everyInterface = family: key: value: {
    "net.${family}.conf.*.${key}" = hardened value;
  };
in
{
  options.security.kernelHardening = {
    enable = lib.mkEnableOption ''
      conservative kernel and network sysctl hardening (dmesg/kernel pointer
      restriction, BPF hardening, no ICMP redirects or source routing, kexec
      disabled, stricter /tmp FIFO and file protections)
    '';

    bootParams = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Also add the low-cost hardening boot parameters slab_nomerge and
        page_alloc.shuffle=1 (take effect after a reboot). Turn off if a
        machine shows a measurable regression.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.kernel.sysctl = {
      # ── Kernel information leaks ──────────────────────────────────────────
      # Only root (CAP_SYSLOG) reads the kernel log; it carries addresses and
      # hardware details. Already the nixpkgs kernel default; pinned.
      "kernel.dmesg_restrict" = hardened 1;
      # Hide kernel pointers from root too (1, the NixOS default, hides them
      # only from users). No perf or bpftrace is installed here; a host that
      # adds kernel profiling sets this back to 1.
      "kernel.kptr_restrict" = hardened 2;

      # ── BPF ───────────────────────────────────────────────────────────────
      # Unprivileged BPF is the usual route for verifier exploits. 1 locks it
      # off until reboot (the kernel default 2 lets root re-enable it).
      # Nothing here loads BPF without CAP_BPF; systemd's IPAddressDeny and
      # Docker run as root.
      "kernel.unprivileged_bpf_disabled" = hardened 1;
      # Constant blinding for every JIT-compiled BPF program, root included.
      # A small cost per program load; cgroup/socket filters are tiny.
      "net.core.bpf_jit_harden" = hardened 2;

      # ── Processes ─────────────────────────────────────────────────────────
      # Parent-only ptrace (Yama 1): gdb/strace on your own children and
      # anything as root still works; another user's or a sibling process
      # cannot be read. Same as the current kernel default; pinned.
      "kernel.yama.ptrace_scope" = hardened 1;
      # Setuid/capability processes never write core dumps that could leak
      # their memory to the invoking user (2 would let root-readable dumps).
      "fs.suid_dumpable" = hardened 0;
      # Refuse kexec of a new kernel at runtime, so root cannot swap the
      # running kernel without a reboot through the signed boot path. One-way
      # until reboot; nothing here uses kexec (`systemctl kexec`).
      "kernel.kexec_load_disabled" = hardened 1;
      # Magic SysRq from the keyboard: 176 = sync (16) + remount read-only
      # (32) + reboot/poweroff (128), the S-U-B of REISUB for a hard hang. The
      # risky functions (SAK, killing processes, memory dumps) stay off; root
      # can still use /proc/sysrq-trigger.
      "kernel.sysrq" = hardened 176;
      # Line disciplines are auto-loaded only for root: unprivileged users
      # cannot pull an old, rarely audited ldisc module into the kernel.
      "dev.tty.ldisc_autoload" = hardened 0;

      # ── Files in world-writable sticky directories (/tmp, /dev/shm) ───────
      # 2 also covers group-writable sticky directories: no opening another
      # user's FIFO or regular file with O_CREAT there (the classic /tmp race).
      "fs.protected_fifos" = hardened 2;
      "fs.protected_regular" = hardened 2;
      # Symlink/hardlink protection: already 1 from systemd; pinned.
      "fs.protected_symlinks" = hardened 1;
      "fs.protected_hardlinks" = hardened 1;

      # ── Network ───────────────────────────────────────────────────────────
      # Ignore ping to broadcast addresses (smurf amplification). Default 1.
      "net.ipv4.icmp_echo_ignore_broadcasts" = hardened 1;
      # Ignore bogus ICMP error responses rather than logging them. Default 1.
      "net.ipv4.icmp_ignore_bogus_error_responses" = hardened 1;
      # SYN cookies when the SYN queue overflows (SYN-flood resilience).
      # Default 1; pinned.
      "net.ipv4.tcp_syncookies" = hardened 1;
      # RFC 1337: drop RSTs for sockets in TIME-WAIT (TIME-WAIT assassination).
      "net.ipv4.tcp_rfc1337" = hardened 1;
    }
    # No ICMP redirects in either direction. None of these hosts is a router
    # whose peers need redirects: even with forwarding on for Mullvad
    # multi-hop or a WireGuard server, peers reach their gateway directly.
    # Accepting them lets anyone on the LAN reroute traffic.
    // everyInterface "ipv4" "accept_redirects" 0
    // everyInterface "ipv4" "secure_redirects" 0
    // everyInterface "ipv4" "send_redirects" 0
    // everyInterface "ipv6" "accept_redirects" 0
    # No source-routed packets (sender-chosen paths around filters).
    # systemd already sets 0 for IPv4; IPv6 is pinned too.
    // everyInterface "ipv4" "accept_source_route" 0
    // everyInterface "ipv6" "accept_source_route" 0;

    boot.kernelParams = lib.mkIf cfg.bootParams [
      # Separate slab caches per type, so a use-after-free in one cache cannot
      # be groomed with objects of another type. Costs a little memory.
      "slab_nomerge"
      # Randomise the page allocator's free lists (built into the nixpkgs
      # kernel, off by default); makes heap layout harder to predict.
      "page_alloc.shuffle=1"
    ];
  };
}
