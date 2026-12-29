# Plan: MikroTik home network managed from this flake

Status: exploration, no hardware bought, no code yet. Prices are Senetic UK,
checked 29/12/2026, inc VAT.

## Requirements

- One cable from the ONT, eight runs to a patch panel, two ceiling APs.
- Configuration declared in this repo and applied from a dev shell, like
  everything else here.

## Hardware

The draft list's switch, the **CSS610-8P-2S+IN, runs SwOS Lite only**. It has
no RouterOS API, SSH or CLI, only a web page and a backup file, so nothing in
Nix can manage it. Every recommendation below runs RouterOS throughout.

### Recommended (about £745 plus panel and DAC)

| Part | Price | Why |
| --- | --- | --- |
| RB5009UPr+S+IN router | £250.18 | Same as the RB5009UG+S+IN, plus 802.3af/at PoE-out on all 8 copper ports (25 W per port, 130 W total). It powers both APs, so the switch needs no PoE. Fanless. |
| CRS310-8G+2S+IN switch | £181.86 | RouterOS v7, 8 × 2.5G, 2 × SFP+. One temperature-controlled fan. |
| 2 × cAP ax | £312.20 | Wi-Fi 6, 802.3af/at PoE-in, 11 W typical and 36 W maximum each. Managed by the router through CAPsMAN. |
| SFP+ DAC cable, 10G | ~£15 | Router SFP+ to switch SFP+. |
| 12-port Cat6 keystone panel | any | As planned. |

Ports:

```
ONT ──► RB5009 ether1 (2.5G, PoE-out off)
        RB5009 ether2 ──► run: AP 1 (PoE)
        RB5009 ether3 ──► run: AP 2 (PoE)
        RB5009 ether4–8  spare (or more runs straight to the router)
        RB5009 sfp-sfpplus1 ══ DAC ══ CRS310 sfp+1
                                       CRS310 ether1–8 ──► the other 6 runs (+2 spare)
```

The router has 7 copper ports left after the ONT, one short of 8 runs, so a
switch is needed anyway. The 2.5G switch ports suit desktops, and so does a
NAS later (Phase 12).

### Alternatives

- **Fanless, 1G (about £680 plus a 48 V supply):** RB5009UG+S+IN (£187.08)
  + CRS112-8P-4S-IN (£178.86) + 2 × cAP ax. The CRS112 gives 802.3af/at only
  on a 48–57 V input, and its box has a 28 V supply, so buy a MikroTik
  48 V PSU (about 67 W of PoE total). Its SFP ports are 1G only, and its
  CPU is slow.
- **Many more runs later:** CRS328-24P-4S+RM (24 PoE ports, 4 SFP+,
  RouterOS). It is a rack unit with two fans, so only worth it in a
  cupboard.
- **The draft list (£688):** works as a network, but the switch stays
  hand-managed.

### Caveats

- Forum reports (anecdotal) describe throughput drops and link flaps when
  RB5009 ether1 runs at 2.5G as the WAN. This does not affect the current
  line (below): 500 Mb/s fits a 1G link, so ether1 can be fixed at 1G. The
  2.5G port only matters if the line goes above 1G later.
- Turn PoE-out off on the ONT port (`poe-out=off`) rather than relying on
  detection.

## ISP: Utility Warehouse Full Fibre 500

- About 500 Mb/s down with a lower upload (check the contracted upload in
  the UW account). Either router copes easily, and 1G between the ONT and
  ether1 is enough.
- Connection: UW's help page lists Full Fibre as **PPPoE (always on)** with
  your own router on a WAN port. That page looks dated. Before switching,
  ask UW for the line's PPPoE username/password and whether a VLAN tag is
  needed. In RouterOS that is a `pppoe-client` on ether1 (or on a VLAN on
  it), MTU 1492, with NAT on the PPPoE interface. The password goes in agenix
  like the other credentials.
- Keep the UW router until the RB5009 is working: swapping back is one cable.

## Software

### Options found

| Project | Model | State (12/2026) | Fit |
| --- | --- | --- | --- |
| [terraform-routeros provider](https://github.com/terraform-routeros/terraform-provider-routeros) + [terranix](https://github.com/terranix/terranix) + OpenTofu | Nix generates Terraform JSON. The provider talks to the RouterOS v7 REST or API. | Provider v1.99.x (MPL-2.0, ~400★). Covers bridge/VLAN, firewall, DHCP, DNS, WireGuard, `wifi_*`/CAPsMAN (RouterOS 7.13+). | **Use this.** |
| [nix-routeros](https://github.com/aleks-sidorenko/nix-routeros) | A library over the stack above | v2 (11/2026), 21★. Profiles only for hAP ax³/ax²/ac², no VLAN or WireGuard options. | A good reference for flake wiring. Too narrow to depend on. |
| [mikrotik.nix](https://github.com/nrabulinski/mikrotik.nix) | NixOS-style module applied through the API | "Very early"; no type checking, no string escaping | Watch. |
| [declarative-routeros](https://github.com/NorfairKing/declarative-routeros) | A full `.rsc` applied with `reset-into`, with a dead man's switch rollback | Since 2023, no licence | Interesting for the router, but it re-imports the whole config each time. |
| [nikrotik](https://github.com/dappermint/nikrotik) | OpenTofu with encrypted state | 12/2026, 0★, refuses create/delete | Too new. |

### Proposed layout

```
network/
├── default.nix          # terranixConfigurations.home + apps (plan, apply)
├── providers.nix        # three provider aliases: router, switch, (APs via CAPsMAN)
├── vlans.nix            # one source of truth: VLAN ids, subnets, names
├── router/
│   ├── interfaces.nix   # bridge, VLAN filtering, PoE-out per port
│   ├── wan.nix          # ether1 PPPoE (UW), NAT, IPv6 PD
│   ├── firewall.nix
│   ├── dhcp-dns.nix
│   ├── wireguard.nix    # could later replace or front wg-home / wg-laptop
│   └── capsman.nix      # wifi_configuration, wifi_provisioning for the cAP ax pair
└── switch/
    └── ports.nix        # trunk on sfp+1, access ports per run
```

- The flake gains a `terranix` input and `just net-plan` / `just net-apply`
  (`tofu plan` / `tofu apply` on the generated JSON).
- **Credentials:** a dedicated RouterOS user per device in a group with only
  the needed policies (`api,rest-api,read,write`). Its password goes in an
  agenix secret (`routeros-admin-<device>.age`, recipients: devtower-intel
  only), passed as `TF_VAR_*` at run time.
- **State:** `terraform.tfstate` holds secrets in plain text. Keep it out of
  the repo: use OpenTofu's state encryption (built in since 1.7) with a key
  in agenix, or keep it on devtower-intel under the restic backup.
- **Transport:** `apis` (API over TLS, 8729) or REST over HTTPS, with
  certificates made on each device. Allow those ports only from the
  management VLAN.

### Starter VLANs (to discuss)

| VLAN | Use |
| --- | --- |
| 10 | Trusted: desktops, laptops |
| 20 | IoT / TV / printer (printing.nix on devtower-intel) |
| 30 | Guests (Wi-Fi only) |
| 99 | Management: router, switch, AP interfaces |

### Bootstrap, once per device

1. Update to the latest RouterOS 7 stable, then reset with
   `/system reset-configuration no-defaults=yes`, keeping a cable to ether2.
2. By hand, add the API user, a certificate and `ip service` api-ssl/www-ssl
   limited to the management subnet.
3. Bring in anything that already exists with `import` blocks, then let
   `tofu apply` own the rest.
4. Keep a serial or MAC-Winbox route as the way back in after a bad apply
   (this provider has no automatic rollback; RouterOS safe mode only covers
   interactive sessions).

## Open questions

- UW PPPoE credentials and VLAN tag (if any), from UW support.
- Where do the patch panel and router live, a cupboard or the open room?
  This decides between the fanless and the fan options.
- Should wg-home / wg-laptop move from devtower-intel to the router?
- Which runs go to which rooms (port map for `switch/ports.nix`)?
