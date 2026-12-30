# Internet speed test

On every machine: all NixOS hosts and stages, and the work Mac
(`modules/software/speedtest.nix`).

```bash
just speedtest                   # all three tools, one after another, compared
just speedtest --go              # one tool: quickest, least data
just speedtest --go --cf         # any combination, compared
just speedtest --download-only   # or --upload-only
just speedtest --json            # results and comparison for scripts
```

`speedtest` takes the same options outside this repository.

| Flag | Tool | Tests against |
|------|------|---------------|
| `--go`, `--speedtest-go` | speedtest-go | nearest Speedtest.net server |
| `--cf`, `--cloudflare` | cfspeedtest | nearest Cloudflare location |
| `--libre`, `--librespeed` | librespeed-cli | nearest LibreSpeed server |
| `--all` | all three | the default |

## Reading the comparison

- Speeds are Mbps (decimal megabits). With two or more results, each shows how
  far it is below the fastest, and the last row is the median.
- A gap over 20% gets a note. A slow server or route can only lower a result,
  so the fastest tool is usually nearest to what the line can do.
- Check the server column first. If LibreSpeed picked a distant server, run it
  again, or pin one: `librespeed-cli --list`, then `librespeed-cli --server ID`.
- Pings go to different servers, so compare a tool with its own earlier runs.
- cfspeedtest reports a speed per file size; the table uses the median of the
  largest size that worked. Its ping is the median reply.
- If a tool fails or is incomplete, the others are still shown and the exit
  status is 1.

## Before running it

- With Mullvad connected, the result is the VPN's speed, not the line's.
- All three can use a few gigabytes on a fast line: mind phone hotspots.
- Each provider sees your public IP address.
- Wi-Fi is often the limit; use a cable to test the line itself.

For speed between two of your own machines, use `iperf3` instead (full NixOS
stages only). The firewall blocks its port, TCP 5201, until you open it.
