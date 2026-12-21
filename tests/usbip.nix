# USB/IP from laptop-intel to devtower-intel (modules/hardware/usbip.nix,
# docs/LAPTOP-TUNNEL.md): `nix build .#checks.x86_64-linux.usbip -L`.
#
# Two VMs with the real module and the real usb-share / usb-remote scripts.
# The full host configurations are far too heavy for a VM test, so the parts
# of them that matter here are reproduced: an `ssh devtower` alias with a
# LocalForward on the laptop (as wireguard-devtower.nix writes it), and on the
# desktop an sshd with NixOS's defaults (remote forwarding allowed,
# GatewayPorts no) and a zsh login shell, as devtower-intel has. The laptop
# has two emulated USB sticks (QEMU usb-storage on their own xHCI controller)
# holding FAT images with different known files. Passwordless sudo is
# test-only: on the real machines usb-share asks for passwords on the ssh -t
# terminal.
#
# Checks: usbipd is not running at boot and its port is not in the firewall;
# sharing makes the stick appear as a block device on the desktop with the
# right contents; the reverse forward binds loopback only and the alias's
# LocalForward is not used; usbipd answers on loopback but not on the
# laptop's own LAN address (IPAddressDeny) nor from the desktop (firewall);
# leaving the session gives the stick back and stops usbipd; and after a
# killed usb-share (a dropped connection) the desktop lets go and
# `usb-share --stop` clears the stale bind. With two shares open at once
# (forward ports 33240 and 33241): ending one, or `usb-remote detach` of its
# port, detaches only that share's port and leaves the other attached, with
# its filesystem mounted and readable from the device; ending the other then
# unmounts and detaches it too.
{ pkgs }:

let
  # FAT images with a known file each, built without root (mtools). The
  # labels tell the sticks apart on the laptop (both have QEMU's vid:pid).
  mkStick = label: text: pkgs.runCommand "usbip-test-${label}.img" { nativeBuildInputs = [ pkgs.dosfstools pkgs.mtools ]; } ''
    truncate -s 16M $out
    mkfs.vfat -n ${label} $out
    echo "${text}" > hello.txt
    mcopy -i $out hello.txt ::/hello.txt
  '';
  stick = mkStick "USBIPTEST" "hello over usbip";
  stick2 = mkStick "USBIPTWO" "second stick";

  # Laptop: busid of the stick with this filesystem label.
  stickBusid = pkgs.writeShellScriptBin "stick-busid" ''
    for b in /sys/block/sd*; do
      [ "$(lsblk -dno LABEL "/dev/$(basename "$b")")" = "$1" ] || continue
      readlink -f "$b" | tr / '\n' | grep -E '^[0-9]+-[0-9]+(\.[0-9]+)*$' | tail -n1
    done
  '';

  # Run on the desktop instead of a login shell (usb-share BUSID -- hold-stick
  # NAME [keep]): reads the stick through the device usb-remote reports, then
  # holds the session open until the test touches /tmp/NAME-release. With
  # "keep" the stick stays mounted at /run/stick-NAME, for usb-remote's
  # cleanup (or another share's) to deal with.
  holdStick = pkgs.writeShellScriptBin "hold-stick" ''
    set -eu
    name=$1 keep=''${2:-}
    dev=''${USB_REMOTE_DEVICES%% *}
    echo "hold-stick $name: USB_REMOTE_DEVICES=$USB_REMOTE_DEVICES port=$USB_REMOTE_PORT"
    test -b "$dev"
    sudo mkdir -p "/run/stick-$name"
    sudo mount -o ro "$dev" "/run/stick-$name"
    sudo cat "/run/stick-$name/hello.txt" > "/tmp/$name-content"
    echo "$USB_REMOTE_PORT" > "/tmp/$name-port"
    [ -n "$keep" ] || sudo umount "/run/stick-$name"
    touch "/tmp/$name-attached"
    while [ ! -e "/tmp/$name-release" ]; do sleep 1; done
  '';
in
pkgs.testers.runNixOSTest {
  name = "usbip";

  nodes = {
    laptop = { nodes, ... }: {
      imports = [ ../modules/hardware/usbip.nix ];
      services.usbipShare.server.enable = true;

      virtualisation.qemu.options = [
        "-device qemu-xhci,id=stickbus"
        "-drive if=none,id=stick,format=raw,readonly=on,file=${stick}"
        "-device usb-storage,bus=stickbus.0,drive=stick"
        "-drive if=none,id=stick2,format=raw,readonly=on,file=${stick2}"
        "-device usb-storage,bus=stickbus.0,drive=stick2"
      ];
      environment.systemPackages = [ stickBusid ];

      users.users.sam-laptop = { isNormalUser = true; extraGroups = [ "wheel" ]; };
      security.sudo.wheelNeedsPassword = false;

      # As wireguard-devtower.nix writes it (HostName an address, as
      # 10.201.0.1 is), including a LocalForward, which usb-share must not
      # pick up (it would clash with an open `ssh devtower`).
      programs.ssh.extraConfig = ''
        Host devtower
          HostName ${nodes.devtower.networking.primaryIPAddress}
          User sam-desktop
          LocalForward 3000 localhost:3000
          IdentityFile ~/.ssh/id_test
          IdentitiesOnly yes
          AddKeysToAgent yes
      '';
    };

    devtower = { pkgs, ... }: {
      imports = [ ../modules/hardware/usbip.nix ];
      services.usbipShare.client.enable = true;

      services.openssh.enable = true;
      programs.zsh.enable = true;
      users.users.sam-desktop = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
        shell = pkgs.zsh;
      };
      security.sudo.wheelNeedsPassword = false;
      environment.systemPackages = [ holdStick ];
    };
  };

  testScript = { nodes, ... }: ''
    start_all()
    laptop.wait_for_unit("multi-user.target")
    devtower.wait_for_unit("sshd.service")

    with subtest("modules loaded, usbipd off at boot, its port not in the firewall"):
        laptop.succeed("test -d /sys/bus/usb/drivers/usbip-host")
        devtower.succeed("test -d /sys/devices/platform/vhci_hcd.0")
        laptop.fail("systemctl is-active usbipd.service")
        laptop.fail("iptables-save | grep -w 3240")

    with subtest("the sticks are on the laptop"):
        laptop.wait_until_succeeds("test -b /dev/disk/by-label/USBIPTEST && test -b /dev/disk/by-label/USBIPTWO")
        laptop.wait_until_succeeds("[ $(usb-share --list | grep -c 46f4:0001) = 2 ]")
        print(laptop.succeed("usb-share --list"))
        busid = laptop.succeed("stick-busid USBIPTEST").strip()
        busid2 = laptop.succeed("stick-busid USBIPTWO").strip()
        assert busid and busid2 and busid != busid2, (busid, busid2)
        laptop_ip = laptop.succeed("ip -4 -o addr show eth1 | awk '{ sub(/\\/.*/, \"\", $4); print $4 }'").strip()

    with subtest("ssh key and pinned host key"):
        laptop.succeed("su - sam-laptop -c 'mkdir -p ~/.ssh && ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_test'")
        pub = laptop.succeed("cat /home/sam-laptop/.ssh/id_test.pub").strip()
        devtower.succeed(
            "install -d -m700 -o sam-desktop -g users ~sam-desktop/.ssh",
            f"echo '{pub}' > ~sam-desktop/.ssh/authorized_keys",
            "chown sam-desktop:users ~sam-desktop/.ssh/authorized_keys",
            "chmod 600 ~sam-desktop/.ssh/authorized_keys",
        )
        hostkey = devtower.succeed("cat /etc/ssh/ssh_host_ed25519_key.pub").strip()
        laptop.succeed(
            f"echo 'devtower,${nodes.devtower.networking.primaryIPAddress} {hostkey}' > /home/sam-laptop/.ssh/known_hosts",
            "chown sam-laptop /home/sam-laptop/.ssh/known_hosts",
        )
        laptop.succeed("su - sam-laptop -c 'ssh -o BatchMode=yes devtower true'")

    # usb-share in the background (a transient unit), so that several can be
    # open at once; NAME names hold-stick's files on the desktop.
    def start_share(unit, b, name, keep=False):
        extra = " keep" if keep else ""
        devtower.succeed(f"rm -f /tmp/{name}-release /tmp/{name}-attached /tmp/{name}-content /tmp/{name}-port")
        laptop.succeed(
            f"systemd-run --unit={unit} --uid=sam-laptop"
            f" -p StandardOutput=file:/tmp/{unit}.log -p StandardError=file:/tmp/{unit}.log"
            f" bash -lc 'usb-share --yes {b} -- hold-stick {name}{extra}; echo \"usb-share rc=$?\"'"
        )
        try:
            devtower.wait_until_succeeds(f"test -e /tmp/{name}-attached", timeout=120)
        except Exception:
            print(laptop.execute(f"cat /tmp/{unit}.log")[1])
            print(devtower.execute("ps -eo pid,ppid,stat,wchan:20,args --forest")[1])
            raise

    def end_share(unit, name):
        devtower.succeed(f"touch /tmp/{name}-release")
        laptop.wait_until_succeeds(f"grep -q 'usb-share rc=' /tmp/{unit}.log", timeout=60)
        log = laptop.succeed(f"cat /tmp/{unit}.log")
        print(log)
        assert "usb-share rc=0" in log, log
        return log

    # A file on a mounted stick on the desktop, read from the device itself
    # (caches dropped), so a detached device shows as an I/O error.
    def read_mounted(name):
        devtower.succeed(f"findmnt /run/stick-{name}")
        return devtower.succeed(f"sync; echo 3 > /proc/sys/vm/drop_caches; cat /run/stick-{name}/hello.txt")

    def assert_clean():
        devtower.wait_until_succeeds("usb-remote list | grep -q 'No USB devices attached'", timeout=60)
        devtower.fail("lsblk -nro NAME | grep -q '^sd'")
        laptop.fail("ls /sys/bus/usb/drivers/usbip-host | grep -qE '^[0-9]+-'")
        laptop.fail("systemctl is-active usbipd.service")
        laptop.wait_until_succeeds("test -b /dev/disk/by-label/USBIPTEST && test -b /dev/disk/by-label/USBIPTWO")

    with subtest("share: the stick appears on the desktop with its contents"):
        start_share("share1", busid, "s1")
        print(laptop.succeed("cat /tmp/share1.log"))
        content = devtower.succeed("cat /tmp/s1-content")
        assert "hello over usbip" in content, content
        print(devtower.succeed("usb-remote list"))
        # Root can read the remote side of each port (/var/run/vhci_hcd)
        devtower.succeed(f"usbip port | grep -F 'usbip://127.0.0.1:33240/{busid}'")
        # Taken from the laptop while shared
        laptop.wait_until_fails("test -e /dev/disk/by-label/USBIPTEST")

    with subtest("transport: loopback only"):
        fwd = devtower.succeed("ss -Hltn 'sport = :33240'").strip()
        assert fwd and all("127.0.0.1:33240" in l for l in fwd.splitlines()), fwd
        # usb-share bypassed the alias's LocalForward
        laptop.fail("ss -Hltn 'sport = :3000' | grep -q .")
        laptop.succeed("systemctl is-active usbipd.service")
        laptop.succeed("timeout 5 bash -c '</dev/tcp/127.0.0.1/3240'")
        # IPAddressDeny: not even this machine's own LAN address
        laptop.fail(f"timeout 5 bash -c '</dev/tcp/{laptop_ip}/3240'")
        # Firewall (and IPAddressDeny) from the desktop's side
        devtower.fail(f"timeout 5 bash -c '</dev/tcp/{laptop_ip}/3240'")

    with subtest("leaving the session gives the stick back"):
        end_share("share1", "s1")
        assert_clean()

    with subtest("dropped connection: the desktop lets go, --stop clears the stale bind"):
        start_share("share2", busid, "s2")
        # usb-share and its ssh die without cleaning up
        laptop.succeed("systemctl kill -s KILL share2.service")
        devtower.wait_until_succeeds("usb-remote list | grep -q 'No USB devices attached'", timeout=120)
        laptop.succeed(f"test -e /sys/bus/usb/drivers/usbip-host/{busid}")
        print(laptop.succeed("su - sam-laptop -c 'usb-share --list; usb-share --stop'"))
        devtower.succeed("touch /tmp/s2-release")
        assert_clean()

    def two_shares(a, b):
        start_share(f"share{a}", busid, a)
        start_share(f"share{b}", busid2, b, keep=True)
        port_a = devtower.succeed(f"cat /tmp/{a}-port").strip()
        port_b = devtower.succeed(f"cat /tmp/{b}-port").strip()
        assert port_a != port_b, (port_a, port_b)
        assert "hello over usbip" in devtower.succeed(f"cat /tmp/{a}-content")
        assert "second stick" in devtower.succeed(f"cat /tmp/{b}-content")
        # The second share moved on to the next forward port
        devtower.succeed(f"usbip port | grep -F 'usbip://127.0.0.1:33240/{busid}'")
        devtower.succeed(f"usbip port | grep -F 'usbip://127.0.0.1:33241/{busid2}'")
        print(devtower.succeed("usb-remote list"))
        return port_a, port_b

    # The second share is still attached, mounted and readable; the first is gone.
    def only_second_left(b):
        devtower.succeed(f"usbip port | grep -F 'usbip://127.0.0.1:33241/{busid2}'")
        devtower.fail(f"usbip port | grep -F 'usbip://127.0.0.1:33240/{busid}'")
        content = read_mounted(b)
        assert "second stick" in content, content
        laptop.succeed(f"test -e /sys/bus/usb/drivers/usbip-host/{busid2}")
        laptop.succeed("systemctl is-active usbipd.service")

    with subtest("concurrent shares: ending one leaves the other attached and mounted"):
        two_shares("A", "B")
        end_share("shareA", "A")
        only_second_left("B")
        laptop.fail(f"test -e /sys/bus/usb/drivers/usbip-host/{busid}")
        laptop.wait_until_succeeds("test -b /dev/disk/by-label/USBIPTEST")
        # Ending B unmounts its stick (cleanup, sudo -n without a terminal) and detaches it
        end_share("shareB", "B")
        devtower.fail("findmnt /run/stick-B")
        assert_clean()

    with subtest("usb-remote detach PORT detaches only that port"):
        port_c, port_d = two_shares("C", "D")
        print(devtower.succeed(f"su - sam-desktop -c 'usb-remote detach {port_c}'"))
        only_second_left("D")
        # C's own cleanup finds its port already gone and leaves D's alone
        log = end_share("shareC", "C")
        assert "already detached" in log, log
        only_second_left("D")
        end_share("shareD", "D")
        devtower.fail("findmnt /run/stick-D")
        assert_clean()
  '';
}
