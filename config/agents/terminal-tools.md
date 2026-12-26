# Terminal tools on this system

These modern CLI tools are installed on the user's machines
(home/modules/shell.nix and git.nix; eza, jq, xh and hyperfine come with the
development tools).
Prefer them to the classic commands when running shell commands:

| Use | Instead of | Notes for non-interactive use |
| --- | --- | --- |
| `rg PATTERN [PATH]` | `grep -r` | Respects .gitignore and skips hidden files; `-uu` searches everything, `-t py` / `-g '*.nix'` filter by type or glob, `-l` lists files, `--json` for machine parsing. Smart case is on (lower-case patterns match any case). |
| `fd PATTERN [PATH]` | `find` | Regex on file names, respects .gitignore; `-H` includes hidden files, `-I` ignored ones, `-e nix` filters by extension, `-t f`/`-t d` files or directories, `-x CMD {}` runs a command per result. |
| `bat FILE` | `cat` for reading code | Syntax highlighting and line numbers. Use `bat --paging=never --style=plain` (or `-pp`) in scripts; plain `cat` is still fine for piping. |
| `eza -la`, `eza --tree --level=2` | `ls -la`, `tree` | Git status column with `--git`. |
| `jq` | ad hoc JSON parsing | |
| `xh` | `curl` for HTTP APIs | |
| `hyperfine 'cmd'` | `time cmd` | Statistical benchmarks with warm-up runs. |
| `sd 'from' 'to' FILE...` | `sed -i 's/from/to/g'` | Regex find and replace without sed's escaping; `-F` for literal strings, `-p` previews without writing. |
| `yq` (mikefarah) | ad hoc YAML/TOML/XML parsing | jq-style queries: `yq '.services.web.image' compose.yaml`, `yq -p toml -o json file.toml`. |
| `dust -d 2 PATH` | `du -sh *` | Space use as a sorted tree; `-n 20` limits rows. |
| `duf` | `df -h` | Filesystems and usage; `duf --json` for parsing. |
| `procs PATTERN` | `ps aux \| grep` | Process search with ports and tree (`--tree`). |
| `difft OLD NEW`, `git dft` | `diff`, `git diff` | Structural diff by syntax tree: moved or reformatted code is not reported as changed. |
| `tldr CMD` | `man CMD` for examples | Example-first cheat sheets (tealdeer). |

Git's pager is `delta` (side-by-side, syntax highlighted). Git only pages
when output goes to a terminal, so `git diff` / `git log -p` in a command
still print plain text; pass `--no-pager` or `| cat` if a tool insists on a
terminal.

Interactive only, do not use in agent commands: `fzf` (fuzzy picker; in the
user's shell: Ctrl+T files, Alt+C directories), `atuin` (Ctrl+R history
search), `lazygit` (git TUI), `glow` without `-p`/a pipe (Markdown viewer),
`watchexec` (runs until stopped) and `zoxide` (`z` / `zi` jump to frequent
directories). `z` is a shell function loaded only
in interactive zsh, so it does not exist in a non-interactive shell; use `cd`
with a full path. The user may mention these; they are part of their workflow.
