//! Hyprland dev layout launcher.
//!
//! Two modes, each with a Zed variant and a Neovim (`--nvim`) variant:
//!
//!   dev-layout [--nvim]         Mode A - the nix-config layout, pinned to
//!                               workspace 2 by static window rules
//!                               (31 on devtower-intel).
//!                               Bound to SUPER + SHIFT + Z (Zed) and
//!                               SUPER + SHIFT + RETURN (Neovim).
//!
//!   dev-layout --new [--nvim]   Mode B - a generic dev layout, placed on the
//!              [PATH]           lowest free workspace in the dynamic pool
//!                               (workspaces 3-5 by default, 32-40 on
//!                               devtower-intel).
//!                               Bound to SUPER + CTRL + Z (Zed) and
//!                               SUPER + CTRL + RETURN (Neovim), both through
//!                               the `dev-layout-pick` project picker.
//!
//! Whichever the editor, a layout is ONE window filling the whole workspace:
//!
//!   Zed     the Zed window alone. It used to share the workspace with two
//!           Kitty terminals in a 75/25 split; those went once devtower-intel
//!           gained a dedicated four-terminal workspace, and Zed's own terminal
//!           panel covers the rest.
//!   Neovim  one Kitty window running nvim. The keybind reference, file tree,
//!           git panel and shell all live inside Neovim as panes and buffers
//!           (see `home/modules/neovim.nix`).
//!
//! With nothing beside the editor there is no split to arrange: dwindle gives a
//! single tiled window the whole workspace.
//!
//! Both modes are placed by STATIC window rules matched on class (and, for
//! Zed, title); the only difference is that Mode A's rules live in the Lua
//! config and Mode B's are registered at launch time, because the target
//! workspace is not known until then. See `register_pool_rules` for why
//! per-launch `hl.exec_cmd` rules are not an option.
//!
//! DIAGNOSTICS
//!
//! When Hyprland execs this binary from a keybind it dup2()s /dev/null over
//! both stdout and stderr, so every `println!` and every error message below is
//! thrown away. Anything the user must actually see therefore goes through
//! `notify` as well as the terminal — see `main`.

use std::env;
use std::ffi::OsStr;
use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Write as _};
use std::path::{Path, PathBuf};
use std::process::{self, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::{bail, ensure, Context, Result};
use colored::Colorize;

/// Default first and last workspace of the generic dev pool. Workspace 1 is the
/// dashboard, workspace 2 is reserved for the nix-config layout, 6 is mail,
/// 7-9 are browsers/comms and 10 is the catch-all, so the pool is 3-5.
/// That is the ten-workspace layout laptop-intel uses.
///
/// The pool used to run 3-6. Workspace 6 was handed to the mail client so that
/// mail has a fixed home like the browsers and comms do; a dev layout landing
/// on top of the mail client would defeat the point of pinning it.
///
/// These are only the DEFAULTS. `60-keybinds.lua` is shared by every device, so
/// a device with a different workspace map overrides them with `hl.env` rather
/// than forking the keybind. devtower-intel runs a 40-workspace layout and sets
/// all three variables in `devices/devtower-intel.lua`: the nix-config layout
/// on 31 and the pool on 32-40. `devices/devtower.lua` pins DaVinci Resolve to
/// workspace 5 and OBS to workspace 6, and `devices/framework.lua` pins Resolve
/// to workspace 5, still inside the default pool; those two can narrow it with
/// `DEV_LAYOUT_POOL_LAST` the same way.
const DEFAULT_POOL_FIRST: u32 = 3;
const DEFAULT_POOL_LAST: u32 = 5;

/// Default workspace the nix-config layout is pinned to by the static window
/// rules. Overridden by `DEV_LAYOUT_NIX_CONFIG_WS`, which must agree with
/// wherever the device's Lua config sends the `nixcfg-*` and nix-config Zed
/// windows: this binary only checks and focuses that workspace, the rules
/// decide where the windows actually land.
const DEFAULT_NIX_CONFIG_WS: u32 = 2;

/// Environment variable that overrides the nix-config layout's workspace.
const NIX_CONFIG_WS_ENV: &str = "DEV_LAYOUT_NIX_CONFIG_WS";

/// Environment variable that overrides where the nix-config repo lives.
const NIX_CONFIG_ENV: &str = "DEV_LAYOUT_NIX_CONFIG";

/// Environment variables that override the dev pool bounds.
const POOL_FIRST_ENV: &str = "DEV_LAYOUT_POOL_FIRST";
const POOL_LAST_ENV: &str = "DEV_LAYOUT_POOL_LAST";

/// Path used when `DEV_LAYOUT_NIX_CONFIG` is unset, relative to $HOME.
const NIX_CONFIG_DEFAULT_REL: &str = "Repos/personal/nix-config";

/// Folder name the nix-config layout's workspace 2 rule matches on.
const NIX_CONFIG_FOLDER: &str = "nix-config";

/// RE2 pattern matching Zed's window class. Zed has no `--class` flag, so every
/// Zed window on the system reports this same class; the title is the only
/// thing that tells two Zed windows apart. The dots are RE2 metacharacters and
/// are escaped so this cannot also match e.g. `devxzedxZed`.
const ZED_CLASS_PATTERN: &str = r"^(dev\.zed\.Zed)$";

/// Kitty class for the Neovim editor window of the nix-config layout.
///
/// Neovim runs inside Kitty, and Kitty DOES support `--class`. That is the one
/// place the Neovim layouts are simpler than the Zed ones: their placement
/// rules match on class alone, so unlike `ZED_CLASS_PATTERN` above they carry
/// no dependency on the project folder name being the window title.
const NIXCFG_NVIM_CLASS: &str = "nixcfg-nvim";

/// Which editor a layout is built around.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Editor {
    Zed,
    Neovim,
}

impl Editor {
    /// Name used in log lines and notifications.
    fn name(self) -> &'static str {
        match self {
            Editor::Zed => "Zed",
            Editor::Neovim => "Neovim",
        }
    }
}

/// Windows a layout is made of, for either editor: the editor and nothing else.
/// This is what Mode B's readiness poll waits to see on the workspace.
const LAYOUT_WINDOWS: usize = 1;

/// How long to wait for a Mode B layout's window to appear on its target
/// workspace, and how often to look.
const WINDOW_WAIT: Duration = Duration::from_secs(10);
const WINDOW_POLL_INTERVAL: Duration = Duration::from_millis(250);

/// A lock file older than this is assumed to belong to a dev-layout run that
/// died without cleaning up. A successful run is bounded by `WINDOW_WAIT` plus
/// a handful of hyprctl round trips, so this is a generous margin.
const LOCK_STALE_AFTER: Duration = Duration::from_secs(60);

fn main() {
    if let Err(err) = run() {
        // `{err:#}` flattens the anyhow context chain onto one line.
        let message = format!("{err:#}");
        eprintln!("{} {}", "dev-layout:".red(), message);
        notify(Urgency::Critical, "dev-layout failed", &message);
        process::exit(1);
    }
}

fn run() -> Result<()> {
    match parse_args(env::args().skip(1).collect())? {
        Mode::Help => {
            print_help();
            Ok(())
        }
        Mode::Version => {
            println!("dev-layout {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        Mode::NixConfig { editor } => nix_config_layout(editor),
        Mode::New {
            path,
            editor,
            remote: None,
        } => new_dev_space(path.as_deref(), editor),
        Mode::New {
            path,
            editor,
            remote: Some(host),
        } => new_remote_dev_space(&host, path.as_deref(), editor),
    }
}

// ── Argument parsing ──────────────────────────────────────────────────

enum Mode {
    Help,
    Version,
    NixConfig {
        editor: Editor,
    },
    New {
        path: Option<String>,
        editor: Editor,
        /// SSH host (an alias from ssh_config) the project lives on, for a
        /// remote dev space; `None` for a local one.
        remote: Option<String>,
    },
}

fn parse_args(args: Vec<String>) -> Result<Mode> {
    let mut new_space = false;
    let mut path: Option<String> = None;
    let mut editor = Editor::Zed;
    let mut remote: Option<String> = None;

    let mut args = args.into_iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "-h" | "--help" => return Ok(Mode::Help),
            "-V" | "--version" => return Ok(Mode::Version),
            "--new" => new_space = true,
            "--nvim" => editor = Editor::Neovim,
            "--remote" => {
                let host = args
                    .next()
                    .context("--remote needs an SSH host, e.g. '--remote devtower'.")?;
                ensure!(
                    is_plain_host(&host),
                    "'{host}' is not a usable SSH host alias for --remote."
                );
                remote = Some(host);
            }
            other if other.starts_with('-') => {
                bail!("Unknown option '{other}'. Run 'dev-layout --help' for usage.")
            }
            other => {
                if path.is_some() {
                    bail!("Too many paths given: only one project path is accepted.");
                }
                path = Some(other.to_string());
            }
        }
    }

    if new_space {
        ensure!(
            remote.is_none() || path.is_some(),
            "--remote needs the project path on that host, e.g. \
             'dev-layout --new --remote devtower ~/Repos/personal/some-project'."
        );
        Ok(Mode::New {
            path,
            editor,
            remote,
        })
    } else {
        ensure!(
            remote.is_none(),
            "--remote only applies to --new; the default mode always opens the local nix-config repo."
        );
        // Mode A always opens the nix-config repo, so a stray path argument
        // would be silently ignored. Say so rather than pretend.
        if let Some(path) = path {
            bail!("A path ('{path}') only applies to --new; the default mode always opens the nix-config repo.");
        }
        Ok(Mode::NixConfig { editor })
    }
}

fn print_help() {
    // The values in effect, so the help reflects a device's `hl.env` overrides.
    // A malformed override falls back to the default here; actually running a
    // layout reports the error instead.
    let nix_ws = nix_config_ws().unwrap_or(DEFAULT_NIX_CONFIG_WS);
    let (pool_first, pool_last) = pool_range().unwrap_or((DEFAULT_POOL_FIRST, DEFAULT_POOL_LAST));

    println!("{}", "dev-layout - Hyprland dev layout launcher".green());
    println!();
    println!("USAGE:");
    println!("    dev-layout                 nix-config layout on workspace {nix_ws}");
    println!("    dev-layout --new [PATH]    generic dev layout on the lowest free");
    println!(
        "                               workspace in the pool \
         ({pool_first}-{pool_last})"
    );
    println!("    dev-layout --nvim          as above, but Neovim in Kitty instead of Zed");
    println!("                               (combines with --new)");
    println!("    dev-layout --new --remote HOST PATH");
    println!("                               dev layout for a project on HOST (an ssh");
    println!("                               alias); PATH is absolute or ~/-relative there.");
    println!("                               Zed uses its SSH remote development, Neovim");
    println!("                               runs over ssh -t in a tinted Kitty");
    println!("    dev-layout --help          show this help");
    println!("    dev-layout --version       show the version");
    println!();
    println!("SHAPE:");
    println!("    Either editor is one window filling the whole workspace:");
    println!("    Zed      the Zed window alone");
    println!("    Neovim   one Kitty window running nvim; the keybind reference, file");
    println!("             tree, git panel and shell are panes and tabs inside Neovim");
    println!();
    println!("Re-running a nix-config layout focuses the existing one rather than");
    println!("stacking a second editor on workspace {nix_ws}.");
    println!();
    println!("PATH defaults to the current directory. Under a Hyprland keybind that is");
    println!("HYPRLAND's working directory, not a terminal's, so pass the project");
    println!("explicitly when launching from a keybind.");
    println!();
    println!("ENVIRONMENT:");
    println!("    {NIX_CONFIG_ENV:<25} override the nix-config repo path");
    println!("    {:<25} (default: $HOME/{NIX_CONFIG_DEFAULT_REL})", "");
    println!(
        "    {NIX_CONFIG_WS_ENV:<25} workspace of the nix-config layout \
         (default: {DEFAULT_NIX_CONFIG_WS})"
    );
    println!(
        "    {POOL_FIRST_ENV:<25} first workspace of the dev pool \
         (default: {DEFAULT_POOL_FIRST})"
    );
    println!(
        "    {POOL_LAST_ENV:<25} last workspace of the dev pool \
         (default: {DEFAULT_POOL_LAST})"
    );
}

// ── Mode A: the nix-config layout ─────────────────────────────────────

/// Launch the nix-config dev layout and let the static workspace 2 window
/// rules place it.
///
/// Placement coupling, worth stating plainly: Zed has no `--class` flag, so
/// every Zed window carries the class `dev.zed.Zed`. The only thing that
/// distinguishes this window from any other Zed window is its TITLE, which
/// Zed sets to the name of the folder it opened. The workspace 2 rule
/// therefore matches class + title `nix-config`, which means the directory
/// this function opens MUST still be named `nix-config` — rename the folder
/// (or point the override at a differently named checkout) and the rule stops
/// firing, so the editor lands on the catch-all workspace instead.
///
/// The Neovim layout has no such problem: Kitty does support `--class`, so its
/// single window is launched as `nixcfg-nvim` and matched on class alone.
fn nix_config_layout(editor: Editor) -> Result<()> {
    // Both the Zed and the Neovim nix-config layouts live on the nix-config
    // workspace (2 by default, DEV_LAYOUT_NIX_CONFIG_WS), so without this a
    // second press of either keybind stacks a fresh editor on top of whatever
    // is already there. Neither mode had the check before, which is why the Zed
    // keybind used to be additive rather than idempotent.
    let nix_ws = nix_config_ws()?;
    if workspace_is_occupied(nix_ws)? {
        println!(
            "{} {}{}",
            "nix-config layout already open on workspace".green(),
            nix_ws.to_string().cyan(),
            "; focusing it.".green()
        );
        focus_workspace(nix_ws)?;
        return Ok(());
    }

    let repo = nix_config_path()?;
    let repo_path = Path::new(&repo);

    // `as_str()` rather than `repo.cyan()`: `repo_path` borrows `repo`, and the
    // colored trait is implemented on `&str`, so this keeps the call a borrow.
    println!(
        "{} {} {} {}",
        "Launching nix-config dev layout:".green(),
        repo.as_str().cyan(),
        "editor:".green(),
        editor.name().cyan()
    );

    if !repo_path.is_dir() {
        warn(&format!(
            "{repo} is not a directory; {} may open an empty window.",
            editor.name()
        ));
    }

    // An independent check, not an `else if`: a path can be a perfectly good
    // directory AND be named something the workspace 2 rule will never match,
    // and that is precisely the case worth warning about. Compared as a path
    // COMPONENT rather than a string suffix, so that a sibling directory named
    // e.g. `old-nix-config` is not mistaken for the real thing.
    // Zed only. The Neovim window carries an explicit --class, so its placement
    // does not depend on the folder name at all and this warning would be a lie.
    if editor == Editor::Zed && repo_path.file_name() != Some(OsStr::new(NIX_CONFIG_FOLDER)) {
        // See the placement coupling note above.
        warn(&format!(
            "repo folder is not named '{NIX_CONFIG_FOLDER}'; the workspace \
             {nix_ws} window rule matches on Zed's title and will not fire."
        ));
    }

    // Spawn the editor. No per-launch rules needed: the static window rules pin
    // the Zed window (class + title) and the Neovim window (class
    // NIXCFG_NVIM_CLASS) alike.
    spawn_editor(editor, repo_path, NIXCFG_NVIM_CLASS)?;

    // Move to workspace 2: it is where the keybind should leave you. This runs
    // a few milliseconds after the spawn, so it usually switches to a
    // still-empty workspace 2; the editor lands on it when it maps, since its
    // rule targets the same workspace. A single window needs no arranging.
    focus_workspace(nix_ws)?;

    println!("{}", "Dev layout ready.".green());
    Ok(())
}

// ── Shared window spawning ────────────────────────────────────────────

/// Spawn a layout's editor window.
///
/// Zed takes the project as an argument. Neovim is launched inside a Kitty
/// window whose `--class` is what the placement rule matches, with the project
/// as the working directory so the file tree, telescope, `:e` and the shell
/// terminal buffer all start there.
///
/// Neovim gets no file argument on purpose: a BARE start (no arguments, no
/// stdin) is what makes `home/modules/neovim.nix` build its in-editor layout
/// of keybind reference, file tree, terminal tab and git panel. Pass it a
/// path and Neovim would treat the launch as "edit this" and build none of it.
fn spawn_editor(editor: Editor, project: &Path, nvim_class: &str) -> Result<()> {
    let mut command = match editor {
        Editor::Zed => {
            let mut c = Command::new("zeditor");
            c.arg("-n").arg(project);
            c
        }
        Editor::Neovim => {
            let mut c = Command::new("kitty");
            c.args(["--class", nvim_class]).arg("-e").arg("nvim");
            c
        }
    };

    // Guarded, because `current_dir` on a missing directory makes `spawn` fail
    // outright and Mode A deliberately warns-and-continues in that case.
    if project.is_dir() {
        command.current_dir(project);
    }

    command
        .spawn()
        .with_context(|| format!("Failed to launch {}", editor.name()))?;
    Ok(())
}

/// Whether a workspace currently holds any windows.
///
/// This is what makes the fixed-workspace layouts idempotent. It reuses the
/// same conservative reading `first_free_pool_workspace` applies to the pool:
/// anything we cannot positively prove is empty counts as occupied, so the
/// failure mode is "focus what is there" rather than "stack another layout".
fn workspace_is_occupied(workspace: u32) -> Result<bool> {
    let json = hyprctl_stdout(&["clients", "-j"])?;
    Ok(clients_on_workspace(&json, workspace)? > 0)
}

/// Resolve the nix-config repo path, honouring the environment override.
fn nix_config_path() -> Result<String> {
    if let Ok(path) = env::var(NIX_CONFIG_ENV) {
        if !path.is_empty() {
            return Ok(path);
        }
    }

    let home = env::var("HOME").context("HOME is unset, cannot locate the nix-config repo")?;
    Ok(format!("{home}/{NIX_CONFIG_DEFAULT_REL}"))
}

// ── Mode B: a generic dev space in the pool ───────────────────────────

/// Launch a generic dev layout on the lowest free workspace in the pool.
///
/// The order below matters, so it is spelled out:
///
///   1. take the pool lock, so two quick presses of the keybind cannot both
///      pick the same "free" workspace;
///   2. resolve the project directory, because it is what the editor opens
///      (and, for Zed, its folder name is what the editor rule matches on),
///      so nothing can be launched without it;
///   3. pick the target workspace;
///   4. register the window rule for this launch;
///   5. launch the editor as a direct child;
///   6. wait for it to actually land, then switch to its workspace.
fn new_dev_space(path: Option<&str>, editor: Editor) -> Result<()> {
    let _lock = PoolLock::acquire()?;

    let project = resolve_project(path, editor)?;
    let target = first_free_pool_workspace()?;

    println!(
        "{} {} {} {}",
        "Launching dev layout for".green(),
        project.path.display().to_string().cyan(),
        "on workspace".green(),
        target.to_string().cyan()
    );

    register_pool_rules(target, project.title.as_deref(), editor)?;

    // A direct child of this process, exactly as Mode A launches its editor:
    // no shell is involved, so nothing needs quoting, and the child inherits
    // OUR working directory rather than the compositor's.
    spawn_editor(editor, &project.path, &pool_nvim_class(target))?;

    // Bounded poll rather than a fixed sleep: Zed's start-up time varies by an
    // order of magnitude between a cold start and a hand-off to a running
    // instance, so any single sleep is either too short or wasteful.
    wait_for_workspace_windows(target, LAYOUT_WINDOWS)?;

    // The window was placed 'silent', so focus never followed it. Switch to
    // the target workspace: SUPER + CTRL + Z and SUPER + CTRL + RETURN open a
    // new dev space and take you to it.
    focus_workspace(target)?;

    println!(
        "{} {}",
        "Dev layout ready on workspace".green(),
        target.to_string().cyan()
    );
    Ok(())
}

/// Class the Mode B Neovim window is launched with, and matched on.
///
/// The target workspace is baked into the class so that two pool layouts can
/// never collide: a leftover `devpool-nvim-4` rule cannot capture a window
/// meant for workspace 5.
fn pool_nvim_class(workspace: u32) -> String {
    format!("devpool-nvim-{workspace}")
}

/// The project a Mode B layout is built around: an absolute, symlink-free path
/// and, for a Zed layout, the folder name Zed will use as the window title.
struct Project {
    path: PathBuf,
    /// The title the Zed editor rule matches on. `None` for a Neovim layout,
    /// whose rule matches its Kitty class alone and never reads the folder
    /// name — so one that is not valid UTF-8, or `/`, which has none, is no
    /// reason to refuse it.
    title: Option<String>,
}

/// Resolve and validate the project directory.
///
/// Canonicalising first is not tidiness. For Zed the folder name IS the
/// editor's window title, and with no `--class` the title is the only thing
/// its rule can tell this Zed window apart by, so it has to be known, and
/// usable in a rule, before anything is launched (`zed_title`). Neovim's Kitty
/// window carries a class of its own, which is all its rule matches. Either
/// way canonicalising also pins down a relative path, which the editor would
/// otherwise resolve against a different working directory than the one this
/// process was started in.
fn resolve_project(path: Option<&str>, editor: Editor) -> Result<Project> {
    let requested: PathBuf = match path {
        Some(path) => PathBuf::from(path),
        None => env::current_dir()
            .context("No project path was given and the working directory cannot be read")?,
    };

    let resolved = fs::canonicalize(&requested).with_context(|| {
        format!(
            "Cannot resolve project path '{}' — check that it exists.",
            requested.display()
        )
    })?;

    ensure!(
        resolved.is_dir(),
        "Project path '{}' is not a directory.",
        resolved.display()
    );

    // With no path given, the working directory is the project. That is right
    // in a terminal and wrong from a keybind, where Hyprland execs through
    // /bin/sh -c and the child inherits the COMPOSITOR's working directory —
    // usually $HOME. Opening $HOME is never what was meant, in either editor
    // (and for Zed it would also set the window title to the home folder's
    // name), so refuse instead.
    if path.is_none() {
        if let Some(home) = env::var_os("HOME") {
            let home_is_project = fs::canonicalize(&home)
                .map(|home| home == resolved)
                .unwrap_or(false);
            if home_is_project {
                bail!(
                    "No project path given and the working directory is your home folder \
                     ('{}'). From a keybind the working directory is Hyprland's, not a \
                     terminal's — pass the project explicitly, e.g. \
                     'dev-layout --new ~/Repos/personal/some-project'.",
                    resolved.display()
                );
            }
        }
    }

    let title = match editor {
        Editor::Zed => Some(zed_title(&resolved)?),
        Editor::Neovim => None,
    };

    Ok(Project {
        path: resolved,
        title,
    })
}

/// The folder name of `dir`, as the window title Zed will give it, checked for
/// use in the Zed editor rule: there must be one (`/` has none), it must be
/// valid UTF-8, and it must fit on one line.
fn zed_title(dir: &Path) -> Result<String> {
    let name = dir
        .file_name()
        .and_then(OsStr::to_str)
        .with_context(|| {
            format!(
                "Project path '{}' has no usable folder name, so the Zed window rule \
                 would have no title to match on.",
                dir.display()
            )
        })?
        .to_string();

    ensure!(
        !name.is_empty() && !name.contains('\n'),
        "Project folder name '{name}' cannot be used in a window rule."
    );

    Ok(name)
}

/// Register the window rule that places this launch's editor.
///
/// WHY NOT `hl.exec_cmd(cmd, { workspace = 'N silent' })`
///
/// A per-launch exec rule attaches to the window spawned by THAT command, by
/// matching the child's pid / the `HL_EXEC_RULE_TOKEN` it is handed. It does
/// beat the static catch-all — but only if the window actually belongs to the
/// process Hyprland spawned. `zeditor` is a single-instance CLI: when Zed is
/// already running it forwards the request to the existing process over IPC and
/// exits immediately, so the window is created by a process Hyprland never
/// spawned and the exec rule never attaches. The editor then falls through to
/// the ws10 catch-all, which is exactly the bug this rewrite fixes. Do not
/// "simplify" this back to exec rules.
///
/// Static rules have no such problem: they are matched at window-map time
/// against class and title and are completely pid-independent, which is why
/// Mode A has always worked. The only thing Mode A gets for free is that its
/// rules can live in the Lua config — a pool workspace is not known until
/// launch time, so Mode B registers the same kind of rule dynamically, one
/// `hyprctl eval` immediately before launching.
///
/// Two details worth keeping:
///
///   * Rules are matched in registration order and the LAST match wins (see the
///     ordering note in `devices/laptop-intel.lua`), so rules registered now,
///     after the config has loaded, beat the catch-all.
///   * The rules outlive this process — they are torn down by a config reload,
///     not by us. Re-registering under a stable name per workspace keeps that
///     bounded, and the previous rule handle is disabled first where the Lua
///     state lets us reach it.
fn register_pool_rules(target: u32, title: Option<&str>, editor: Editor) -> Result<()> {
    let expression = pool_rules_expression(target, title, editor)?;
    hyprctl(&["eval", expression.as_str()])
        .context("Failed to register the window rule for this dev space")
}

/// Build the Lua that `register_pool_rules` hands to `hyprctl eval`.
///
/// Split out from the hyprctl call so the text can be unit tested: a mistake
/// here does not fail loudly, it just leaves a window on the wrong workspace.
///
/// Only the editor rule is registered and retired. Zed layouts used to add a
/// `dev-layout-pool-N-term` rule for their side terminals, and this used to
/// retire that name too. It no longer does: such a rule can only survive in a
/// Hyprland session that ran the old binary, it matches the `devpool-term-N`
/// class that nothing launches any more, so it cannot misplace a window, and
/// the next config reload clears it anyway.
fn pool_rules_expression(target: u32, title: Option<&str>, editor: Editor) -> Result<String> {
    let rule_name = lua_string(&format!("dev-layout-pool-{target}-editor"))?;
    let workspace = lua_string(&format!("{target} silent"))?;

    // Zed has no `--class`, so its rule must pin class AND title, which is what
    // couples Mode B placement to the project folder name. Kitty does support
    // `--class`, so the Neovim rule matches class alone: a project whose folder
    // is named something unexpected still lands on the right workspace.
    let editor_match = match editor {
        Editor::Zed => {
            let name = title.context("A Zed window rule needs the project folder name")?;
            let class = lua_string(ZED_CLASS_PATTERN)?;
            let title = lua_string(&format!("^({})$", re2_escape(name)))?;
            format!("{{ class = {class}, title = {title} }}")
        }
        Editor::Neovim => {
            let class = lua_string(&format!("^({})$", re2_escape(&pool_nvim_class(target))))?;
            format!("{{ class = {class} }}")
        }
    };

    // One expression, on one line. An immediately-invoked function is used
    // rather than a `do ... end` block so the text is valid both as a chunk and
    // as an expression, whichever way `hyprctl eval` chooses to wrap it. The
    // registry bookkeeping is wrapped in pcall throughout: if the Lua state
    // does not expose `_G`, we simply lose the ability to disable the previous
    // rule, and registration itself must still go through.
    Ok(format!(
        "(function() \
         local store = nil; \
         pcall(function() _G.__dev_layout_rules = _G.__dev_layout_rules or {{}}; \
         store = _G.__dev_layout_rules end); \
         local name = {rule_name}; \
         if store then local old = store[name]; store[name] = nil; \
         if old then pcall(function() old:set_enabled(false) end) end end; \
         local rule = hl.window_rule({{ name = name, \
         match = {editor_match}, \
         workspace = {workspace} }}); \
         if store then store[name] = rule end; \
         end)()"
    ))
}

// ── Mode B over SSH: a project on another machine ─────────────────────
//
// laptop-intel works as a thin client to devtower-intel, so the picker
// (`dev-layout-pick`) also lists the desktop's repositories and hands them
// here as `--remote <host> ~/Repos/<account>/<project>`. The editor runs
// against the remote checkout:
//
//   Zed     `zeditor -n ssh://<host>/<path>`: Zed's own remote development
//           (UI here; files, git, terminals and language servers there).
//   Neovim  Kitty running `ssh -t <host> 'cd <path> && exec nvim'`.
//
// Neovim's window keeps its per-workspace Kitty class, so it is placed by the
// same pool rule as a local one. Zed's cannot be: a remote Zed window maps
// with the title "empty project" and only takes the folder name once the SSH
// connection is up, after the moment a title rule is checked. So the remote
// Zed window is found by ADDRESS instead: every Zed window that exists before
// the launch is noted, the first new one is the project's, and it is moved
// onto the pool workspace (from wherever the overflow handler parked it).

/// Background for a remote Neovim layout's Kitty: the tint the laptop's `ssh`
/// wrapper gives an interactive `ssh devtower` (home/laptop.nix), so a remote
/// editor is never mistaken for a local one.
const REMOTE_KITTY_BACKGROUND: &str = "#2a1b36";

/// Zed's window class, as `hyprctl clients -j` reports it.
const ZED_CLASS: &str = "dev.zed.Zed";

/// How long a remote Zed window may take to appear. Longer than `WINDOW_WAIT`:
/// a cold Zed start is slower than a Kitty one.
const REMOTE_ZED_WAIT: Duration = Duration::from_secs(20);

/// An SSH host alias safe to pass as one argument and to put in a URL: no
/// option-looking leading dash, no spaces, slashes or shell syntax.
fn is_plain_host(host: &str) -> bool {
    !host.is_empty()
        && !host.starts_with('-')
        && host
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "._-@".contains(c))
}

/// A project on another machine. The path is kept as given (absolute, or
/// relative to the remote home as `~/...`): it is never resolved here, the
/// remote side does that.
struct RemoteProject {
    host: String,
    path: String,
}

fn resolve_remote_project(host: &str, path: &str) -> Result<RemoteProject> {
    ensure!(
        path.starts_with('/') || path.starts_with("~/"),
        "Remote project path '{path}' must be absolute or start with '~/'."
    );
    ensure!(
        !path.contains('\n') && !path.contains('\0'),
        "Remote project path '{path}' contains a newline or NUL."
    );

    let path = path.trim_end_matches('/');
    let name = path.rsplit('/').next().unwrap_or("");
    ensure!(
        !name.is_empty() && name != "~" && name != "." && name != "..",
        "Remote project path '{path}' has no usable folder name."
    );

    Ok(RemoteProject {
        host: host.to_string(),
        path: path.to_string(),
    })
}

/// The `ssh://` URL Zed's CLI opens: `ssh://host/abs/path` for an absolute
/// path, `ssh://host/~/rel` for one under the remote home.
fn zed_remote_url(project: &RemoteProject) -> String {
    let path = project.path.strip_prefix('/').unwrap_or(&project.path);
    format!("ssh://{}/{}", project.host, path)
}

/// Single-quote `text` for a POSIX shell.
fn sh_quote(text: &str) -> String {
    format!("'{}'", text.replace('\'', r"'\''"))
}

/// The command the remote login shell runs for a Neovim layout. A leading
/// `~/` stays outside the quotes so the remote shell expands it.
fn remote_nvim_command(path: &str) -> String {
    let dir = match path.strip_prefix("~/") {
        Some(rest) => format!("~/{}", sh_quote(rest)),
        None => sh_quote(path),
    };
    format!("cd -- {dir} && exec nvim")
}

fn spawn_remote_editor(editor: Editor, project: &RemoteProject, nvim_class: &str) -> Result<()> {
    let mut command = match editor {
        Editor::Zed => {
            let mut c = Command::new("zeditor");
            c.arg("-n").arg(zed_remote_url(project));
            c
        }
        Editor::Neovim => {
            let mut c = Command::new("kitty");
            c.args(["--class", nvim_class])
                .args(["-o", &format!("background={REMOTE_KITTY_BACKGROUND}")])
                .arg("-e")
                .arg("ssh")
                // -t: nvim needs a terminal. LogLevel=ERROR hides the
                // "could not request local forwarding" warnings when another
                // session already holds the alias's port forwards.
                .args(["-t", "-o", "LogLevel=ERROR"])
                .arg(&project.host)
                .arg(remote_nvim_command(&project.path));
            c
        }
    };

    command
        .spawn()
        .with_context(|| format!("Failed to launch {}", editor.name()))?;
    Ok(())
}

fn new_remote_dev_space(host: &str, path: Option<&str>, editor: Editor) -> Result<()> {
    let _lock = PoolLock::acquire()?;

    let path = path.context("--remote needs the project path on that host.")?;
    let project = resolve_remote_project(host, path)?;
    let target = first_free_pool_workspace()?;

    println!(
        "{} {}:{} {} {}",
        "Launching remote dev layout for".green(),
        project.host.cyan(),
        project.path.cyan(),
        "on workspace".green(),
        target.to_string().cyan()
    );

    match editor {
        Editor::Neovim => {
            register_pool_rules(target, None, editor)?;
            spawn_remote_editor(editor, &project, &pool_nvim_class(target))?;
        }
        Editor::Zed => {
            let before = zed_window_addresses(&hyprctl_stdout(&["clients", "-j"])?)?;
            spawn_remote_editor(editor, &project, "")?;
            let address = wait_for_new_zed_window(&before)?;
            move_window_to_workspace(&address, target)?;
        }
    }

    wait_for_workspace_windows(target, LAYOUT_WINDOWS)?;
    focus_workspace(target)?;

    println!(
        "{} {}",
        "Remote dev layout ready on workspace".green(),
        target.to_string().cyan()
    );
    Ok(())
}

/// Poll until a Zed window that was not in `before` appears; return its address.
fn wait_for_new_zed_window(before: &[String]) -> Result<String> {
    let deadline = Instant::now() + REMOTE_ZED_WAIT;
    loop {
        let now = zed_window_addresses(&hyprctl_stdout(&["clients", "-j"])?)?;
        if let Some(address) = now.into_iter().find(|a| !before.contains(a)) {
            return Ok(address);
        }
        if Instant::now() >= deadline {
            bail!(
                "No new Zed window appeared within {}s; check Zed's remote connection.",
                REMOTE_ZED_WAIT.as_secs()
            );
        }
        thread::sleep(WINDOW_POLL_INTERVAL);
    }
}

/// Move the window at `address` onto `workspace` without following it.
fn move_window_to_workspace(address: &str, workspace: u32) -> Result<()> {
    ensure!(
        address.len() > 2
            && address.starts_with("0x")
            && address[2..].chars().all(|c| c.is_ascii_hexdigit()),
        "Unexpected window address '{address}'."
    );
    let class = lua_string(ZED_CLASS)?;
    let expression = format!(
        "function() for _, w in ipairs(hl.get_windows({{ class = {class} }})) do \
         if w.address == \"{address}\" then \
         hl.dispatch(hl.dsp.window.move({{ window = w, workspace = {workspace}, follow = false }})) \
         end end end"
    );
    hyprctl(&["dispatch", expression.as_str()])
        .with_context(|| format!("Failed to move the Zed window to workspace {workspace}"))
}

/// Addresses of every Zed window in `hyprctl clients -j`, with the same
/// key-scanning approach as `parse_workspace_windows`.
///
/// Each client object opens with its own "address" key, a `0x...` hex value,
/// so a client's "class" lies between its address and the next client's. The
/// nested "workspace" object has an "address" key too, but its value is the
/// workspace id ("51"), so only `0x` values count as a client boundary.
/// `"initialClass":` differs in case and is not matched.
fn zed_window_addresses(json: &str) -> Result<Vec<String>> {
    const ADDRESS_KEY: &str = "\"address\":";
    const CLASS_KEY: &str = "\"class\":";

    let trimmed = json.trim();
    ensure!(
        trimmed.starts_with('[') && trimmed.ends_with(']'),
        "hyprctl clients -j did not return a JSON array."
    );

    // (start of the client's text after its address, the address)
    let mut clients: Vec<(usize, String)> = Vec::new();
    let mut offset = 0;
    while let Some(pos) = trimmed[offset..].find(ADDRESS_KEY) {
        let value_start = offset + pos + ADDRESS_KEY.len();
        if let Some(value) = read_json_string(&trimmed[value_start..]) {
            if value.starts_with("0x") {
                clients.push((value_start, value));
            }
        }
        offset = value_start;
    }

    let mut found = Vec::new();
    for (i, (start, address)) in clients.iter().enumerate() {
        let end = clients.get(i + 1).map_or(trimmed.len(), |(next, _)| *next);
        let object = &trimmed[*start..end];
        let class = object
            .find(CLASS_KEY)
            .and_then(|pos| read_json_string(&object[pos + CLASS_KEY.len()..]));
        if class.as_deref() == Some(ZED_CLASS) {
            found.push(address.clone());
        }
    }
    Ok(found)
}

/// Read a leading JSON string without escapes (addresses and class names have
/// none); `None` if it is not one.
fn read_json_string(text: &str) -> Option<String> {
    let body = text.trim_start().strip_prefix('"')?;
    let end = body.find('"')?;
    let value = &body[..end];
    if value.contains('\\') {
        return None;
    }
    Some(value.to_string())
}

/// Find the lowest workspace in the pool that holds no windows.
///
/// A workspace counts as free if Hyprland does not know about it yet, or if it
/// exists with a window count of zero. Anything we cannot positively prove is
/// empty is treated as occupied.
fn first_free_pool_workspace() -> Result<u32> {
    let (first, last) = pool_range()?;
    let occupied = occupied_workspaces()?;

    for ws in first..=last {
        if !occupied.contains(&i64::from(ws)) {
            return Ok(ws);
        }
    }

    let count = last - first + 1;
    bail!(
        "No free workspace in the dev pool ({first}-{last}); all {count} are in use. \
         Close a dev space or use one of them directly."
    )
}

/// The nix-config layout's workspace, after applying the environment override.
fn nix_config_ws() -> Result<u32> {
    nix_config_ws_from(&env_lookup)
}

/// The dev pool bounds, after applying the environment overrides.
fn pool_range() -> Result<(u32, u32)> {
    pool_range_from(&env_lookup)
}

/// Read an environment variable for the workspace settings. Unset and not
/// valid UTF-8 both read as `None`, i.e. "use the default".
fn env_lookup(name: &str) -> Option<String> {
    env::var(name).ok()
}

/// `nix_config_ws` over an arbitrary variable source, so tests never have to
/// mutate the process environment (which races with parallel tests).
fn nix_config_ws_from(lookup: &dyn Fn(&str) -> Option<String>) -> Result<u32> {
    workspace_setting(lookup, NIX_CONFIG_WS_ENV, DEFAULT_NIX_CONFIG_WS)
}

/// `pool_range` over an arbitrary variable source; see `nix_config_ws_from`.
fn pool_range_from(lookup: &dyn Fn(&str) -> Option<String>) -> Result<(u32, u32)> {
    let first = workspace_setting(lookup, POOL_FIRST_ENV, DEFAULT_POOL_FIRST)?;
    let last = workspace_setting(lookup, POOL_LAST_ENV, DEFAULT_POOL_LAST)?;
    let nix_ws = nix_config_ws_from(lookup)?;

    ensure!(
        first <= last,
        "{POOL_FIRST_ENV} ({first}) is above {POOL_LAST_ENV} ({last}); the dev pool is empty."
    );
    ensure!(
        !(first..=last).contains(&nix_ws),
        "The dev pool ({first}-{last}) covers workspace {nix_ws}, which is reserved \
         for the nix-config layout ({NIX_CONFIG_WS_ENV})."
    );

    Ok((first, last))
}

/// Read one workspace number from `lookup`, falling back to `default`.
fn workspace_setting(
    lookup: &dyn Fn(&str) -> Option<String>,
    name: &str,
    default: u32,
) -> Result<u32> {
    let ws = match lookup(name) {
        Some(raw) if !raw.trim().is_empty() => raw
            .trim()
            .parse::<u32>()
            .with_context(|| format!("{name} must be a workspace number, but is '{raw}'"))?,
        // Unset, empty, or not valid UTF-8: use the default.
        _ => default,
    };
    ensure!(
        ws >= 1,
        "{name} must be at least 1; workspace 0 does not exist."
    );
    Ok(ws)
}

/// Ids of every workspace that currently holds at least one window.
///
/// Fails CLOSED. An unparsable or unexpected response must never be read as
/// "nothing is occupied", because that answer hands out the first pool
/// workspace and drops somebody's windows on top of an existing layout.
fn occupied_workspaces() -> Result<Vec<i64>> {
    let json = hyprctl_stdout(&["workspaces", "-j"])?;
    let trimmed = json.trim();

    ensure!(
        trimmed.starts_with('[') && trimmed.ends_with(']'),
        "hyprctl workspaces -j did not return a JSON array; refusing to guess which \
         workspaces are free."
    );

    let workspaces = parse_workspace_windows(trimmed)?;
    ensure!(
        !workspaces.is_empty(),
        "hyprctl workspaces -j listed no workspaces at all, which cannot be true while \
         Hyprland is running; refusing to guess which workspaces are free."
    );

    Ok(workspaces
        .into_iter()
        .filter(|(_, windows)| *windows > 0)
        .map(|(id, _)| id)
        .collect())
}

/// Pull the `(id, windows)` pair out of every object in `hyprctl workspaces -j`.
///
/// This is a deliberately small scanner rather than a JSON dependency: the
/// crate carries only anyhow and colored, and adding serde_json would mean
/// regenerating the workspace Cargo.lock that the nix build pins.
///
/// It is safe against string values that look like keys, because Hyprland
/// escapes quotes inside JSON strings: a window title containing `id":` shows
/// up as `\"id\":`, which never matches the `"id":` byte sequence searched for
/// here. Note also that `"monitorID":` differs in case and so is not matched.
fn parse_workspace_windows(json: &str) -> Result<Vec<(i64, i64)>> {
    let mut found = Vec::new();
    let mut rest = json;

    while let Some(pos) = rest.find(ID_KEY) {
        rest = &rest[pos + ID_KEY.len()..];

        // Refuse to skip a workspace we cannot identify: silently dropping it
        // would make an occupied workspace look free.
        let id = read_int(rest).context(
            "hyprctl workspaces -j contained a workspace with no readable id; refusing to \
             guess which workspaces are free.",
        )?;

        // The window count for this workspace lies between this "id" key and
        // the next one, i.e. inside the same JSON object.
        let object_end = rest.find(ID_KEY).unwrap_or(rest.len());
        let object = &rest[..object_end];

        // If the count is missing or unparsable, assume the workspace is busy.
        // Never claim a workspace we cannot prove is empty.
        let windows = object
            .find(WINDOWS_KEY)
            .and_then(|pos| read_int(&object[pos + WINDOWS_KEY.len()..]))
            .unwrap_or(1);

        found.push((id, windows));
    }

    Ok(found)
}

/// Count the windows currently sitting on `workspace`, from `hyprctl clients -j`.
///
/// Same scanning approach, and the same fail-closed stance: an unrecognisable
/// response is an error, not "no windows yet".
fn clients_on_workspace(json: &str, workspace: u32) -> Result<usize> {
    const WORKSPACE_KEY: &str = "\"workspace\":";

    let trimmed = json.trim();
    ensure!(
        trimmed.starts_with('[') && trimmed.ends_with(']'),
        "hyprctl clients -j did not return a JSON array."
    );

    let mut count = 0;
    let mut rest = trimmed;

    while let Some(pos) = rest.find(WORKSPACE_KEY) {
        rest = &rest[pos + WORKSPACE_KEY.len()..];

        // Each client's "workspace" value is an object holding the id, so the
        // first "id" after this key belongs to this client.
        let object_end = rest.find(WORKSPACE_KEY).unwrap_or(rest.len());
        let object = &rest[..object_end];

        let id = object
            .find(ID_KEY)
            .and_then(|pos| read_int(&object[pos + ID_KEY.len()..]))
            .context("hyprctl clients -j contained a client with no readable workspace id.")?;

        if id == i64::from(workspace) {
            count += 1;
        }
    }

    Ok(count)
}

const ID_KEY: &str = "\"id\":";
const WINDOWS_KEY: &str = "\"windows\":";

/// Read a leading (optionally negative) integer, skipping leading whitespace.
fn read_int(text: &str) -> Option<i64> {
    let text = text.trim_start();
    let (negative, digits_start) = match text.strip_prefix('-') {
        Some(rest) => (true, rest),
        None => (false, text),
    };

    let digits: String = digits_start
        .chars()
        .take_while(char::is_ascii_digit)
        .collect();
    if digits.is_empty() {
        return None;
    }

    let value: i64 = digits.parse().ok()?;
    Some(if negative { -value } else { value })
}

// ── The pool lock ─────────────────────────────────────────────────────

/// An exclusive lock over "picking and filling a pool workspace".
///
/// Without it, two quick presses of SUPER + CTRL + Z (or SUPER + CTRL +
/// RETURN) both sample the free workspace before either has opened a window,
/// both get the same answer, and two projects land on top of each other.
/// The whole run is held, not just the sampling, because the workspace does
/// not look occupied until its first window maps — roughly a second later.
///
/// O_EXCL creation is the lock; the file is removed on drop. A lock left behind
/// by a run that died is reclaimed once it is older than `LOCK_STALE_AFTER`.
struct PoolLock {
    path: PathBuf,
}

impl PoolLock {
    fn acquire() -> Result<Self> {
        let path = lock_path();

        if let Some(lock) = Self::try_create(&path)? {
            return Ok(lock);
        }

        if lock_is_stale(&path) {
            // Best effort: if the removal races another process the retry
            // below simply fails again, which is the safe outcome.
            let _ = fs::remove_file(&path);
            if let Some(lock) = Self::try_create(&path)? {
                return Ok(lock);
            }
        }

        bail!(
            "Another 'dev-layout --new' is still setting up a dev space (lock: {}). \
             Wait for it to finish, or remove that file if nothing is running.",
            path.display()
        )
    }

    /// `Ok(None)` means somebody else holds the lock.
    fn try_create(path: &Path) -> Result<Option<Self>> {
        match OpenOptions::new().write(true).create_new(true).open(path) {
            Ok(mut file) => {
                // Purely for the human who finds a stale lock file.
                let _ = writeln!(file, "{}", process::id());
                Ok(Some(Self {
                    path: path.to_path_buf(),
                }))
            }
            Err(err) if err.kind() == ErrorKind::AlreadyExists => Ok(None),
            Err(err) => {
                Err(err).with_context(|| format!("Cannot create lock file {}", path.display()))
            }
        }
    }
}

impl Drop for PoolLock {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
    }
}

fn lock_path() -> PathBuf {
    // $XDG_RUNTIME_DIR is per-user, on tmpfs, and cleared at logout, so a lock
    // can never survive into the next session.
    if let Some(dir) = env::var_os("XDG_RUNTIME_DIR") {
        if !dir.is_empty() {
            return PathBuf::from(dir).join("dev-layout.lock");
        }
    }

    let user = env::var("USER").unwrap_or_else(|_| "unknown".to_string());
    PathBuf::from("/tmp").join(format!("dev-layout-{user}.lock"))
}

fn lock_is_stale(path: &Path) -> bool {
    fs::metadata(path)
        .and_then(|meta| meta.modified())
        // A modification time in the future yields Err here, which is read as
        // "not stale" — the conservative answer.
        .map(|modified| {
            modified
                .elapsed()
                .map(|age| age > LOCK_STALE_AFTER)
                .unwrap_or(false)
        })
        .unwrap_or(false)
}

// ── Hyprland plumbing ─────────────────────────────────────────────────

/// Wait until `expected` windows are sitting on `workspace`.
///
/// Bounded, and it does not pretend to have succeeded: on timeout the caller
/// reports the failure rather than switching to a workspace that never filled.
fn wait_for_workspace_windows(workspace: u32, expected: usize) -> Result<()> {
    let deadline = Instant::now() + WINDOW_WAIT;
    let mut seen;

    loop {
        let json = hyprctl_stdout(&["clients", "-j"])?;
        seen = clients_on_workspace(&json, workspace)?;

        if seen >= expected {
            return Ok(());
        }
        if Instant::now() >= deadline {
            break;
        }
        thread::sleep(WINDOW_POLL_INTERVAL);
    }

    bail!(
        "Only {seen} of {expected} windows reached workspace {workspace} within {}s; \
         check the window rule for this dev space.",
        WINDOW_WAIT.as_secs()
    )
}

/// Switch to `workspace`, making it the active one.
fn focus_workspace(workspace: u32) -> Result<()> {
    let expression = format!("hl.dsp.focus({{ workspace = {workspace} }})");
    hyprctl(&["dispatch", expression.as_str()])
}

/// Run a hyprctl command and check for errors.
fn hyprctl(args: &[&str]) -> Result<()> {
    hyprctl_stdout(args).map(|_| ())
}

/// Run a hyprctl command, check for errors, and return its stdout.
///
/// hyprctl reports Lua evaluation failures on STDOUT with an `error:` prefix
/// (and exits 7), so both the exit status and the output are inspected.
fn hyprctl_stdout(args: &[&str]) -> Result<String> {
    let output = Command::new("hyprctl")
        .args(args)
        .output()
        .context("Failed to run hyprctl")?;

    let stdout = String::from_utf8_lossy(&output.stdout).into_owned();

    if !output.status.success() || stdout.trim_start().starts_with("error:") {
        let stderr = String::from_utf8_lossy(&output.stderr);
        let detail = if stdout.trim().is_empty() {
            stderr.trim().to_string()
        } else {
            stdout.trim().to_string()
        };
        anyhow::bail!("hyprctl {} failed: {}", args.join(" "), detail);
    }

    Ok(stdout)
}

// ── Lua and RE2 quoting ───────────────────────────────────────────────

/// Wrap `text` in a Lua long-bracket string at level 2: `[==[ … ]==]`.
///
/// Long brackets are used rather than quotes because the values here are RE2
/// patterns full of backslashes, and a long bracket applies no escaping at all
/// — what is written is what RE2 receives. Level 2 rather than the bare `[[ ]]`
/// so that content containing `]` or `]]` (a plausible thing for a folder name
/// to contain, and the case the previous helper got wrong) needs no thought: a
/// level-2 string is closed only by the exact sequence `]==]`.
fn lua_string(text: &str) -> Result<String> {
    ensure!(
        !text.contains("]==]"),
        "Cannot embed ']==]' in a Lua long-bracket string: {text}"
    );
    // Lua discards a newline immediately after the opening bracket, which would
    // silently change the value.
    ensure!(
        !text.starts_with('\n'),
        "Cannot embed a leading newline in a Lua long-bracket string: {text}"
    );

    Ok(format!("[==[{text}]==]"))
}

/// Escape RE2 metacharacters so `text` matches itself literally.
///
/// A project folder name is user data: `my.app`, `client (2024)`, `v1+fix` and
/// `[wip]` are all legal directory names and all contain metacharacters. Left
/// unescaped, `my.app` would also match `myXapp`, and `[wip]` would compile to
/// a character class that matches a single letter — or fail to compile at all,
/// which Hyprland's rule parser reports by silently never matching.
///
/// Only the true metacharacters are escaped, and only ASCII ones: RE2 accepts a
/// backslash before any ASCII punctuation but rejects it before a non-ASCII
/// character, so anything outside ASCII is passed through untouched.
fn re2_escape(text: &str) -> String {
    const META: &str = r"\.+*?()|[]{}^$";

    let mut escaped = String::with_capacity(text.len());
    for ch in text.chars() {
        if META.contains(ch) {
            escaped.push('\\');
        }
        escaped.push(ch);
    }
    escaped
}

// ── User-visible messages ─────────────────────────────────────────────

enum Urgency {
    Normal,
    Critical,
}

/// Print a warning and put it on screen.
fn warn(message: &str) {
    println!("{} {}", "Warning:".yellow(), message.yellow());
    notify(Urgency::Normal, "dev-layout", message);
}

/// Put `message` on screen, because stdout and stderr go nowhere.
///
/// Hyprland dup2()s /dev/null over both streams of anything it execs, so a
/// binary launched from a keybind cannot report anything by printing. Best
/// effort by design: a missing notification daemon must never turn into a
/// second failure on top of the one being reported.
fn notify(urgency: Urgency, summary: &str, body: &str) {
    let level = match urgency {
        Urgency::Normal => "normal",
        Urgency::Critical => "critical",
    };

    let sent = Command::new("notify-send")
        .args([
            "--app-name",
            "dev-layout",
            "--urgency",
            level,
            summary,
            body,
        ])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false);

    if sent {
        return;
    }

    // No notification daemon (or no libnotify): fall back to Hyprland's own
    // on-screen notification. -1 is "no icon", 0 is the default colour.
    let text = format!("{summary}: {body}");
    let _ = Command::new("hyprctl")
        .args(["notify", "-1", "6000", "0", text.as_str()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| (*s).to_string()).collect()
    }

    // ── Layout shape ──────────────────────────────────────────────────

    #[test]
    fn every_layout_is_a_single_window() {
        // Neither editor gets side terminals any more, so Mode B's readiness
        // poll waits for exactly one window whichever editor it launched.
        assert_eq!(LAYOUT_WINDOWS, 1);
    }

    // ── Argument parsing ──────────────────────────────────────────────

    #[test]
    fn nvim_flag_selects_neovim_in_either_mode() {
        match parse_args(args(&["--nvim"])).unwrap() {
            Mode::NixConfig { editor } => assert_eq!(editor, Editor::Neovim),
            _ => panic!("expected Mode A"),
        }
        // Flag order does not matter: dev-layout-pick appends --nvim AFTER
        // the path it picked.
        match parse_args(args(&["--new", "/some/project", "--nvim"])).unwrap() {
            Mode::New {
                path,
                editor,
                remote,
            } => {
                assert_eq!(remote, None);
                assert_eq!(path.as_deref(), Some("/some/project"));
                assert_eq!(editor, Editor::Neovim);
            }
            _ => panic!("expected Mode B"),
        }
    }

    // ── Remote dev spaces ─────────────────────────────────────────────

    #[test]
    fn remote_flag_takes_a_host_and_needs_a_path() {
        match parse_args(args(&[
            "--new",
            "--remote",
            "devtower",
            "~/Repos/personal/x",
            "--nvim",
        ]))
        .unwrap()
        {
            Mode::New {
                path,
                editor,
                remote,
            } => {
                assert_eq!(remote.as_deref(), Some("devtower"));
                assert_eq!(path.as_deref(), Some("~/Repos/personal/x"));
                assert_eq!(editor, Editor::Neovim);
            }
            _ => panic!("expected Mode B"),
        }
        assert!(parse_args(args(&["--new", "--remote"])).is_err());
        assert!(parse_args(args(&["--new", "--remote", "devtower"])).is_err());
        assert!(parse_args(args(&["--remote", "devtower"])).is_err());
        assert!(parse_args(args(&["--new", "--remote", "-oProxyCommand=x", "/p"])).is_err());
        assert!(parse_args(args(&["--new", "--remote", "a b", "/p"])).is_err());
    }

    #[test]
    fn remote_paths_must_be_absolute_or_home_relative() {
        assert!(resolve_remote_project("devtower", "Repos/x").is_err());
        assert!(resolve_remote_project("devtower", "~").is_err());
        assert!(resolve_remote_project("devtower", "~/").is_err());
        assert!(resolve_remote_project("devtower", "/").is_err());
        let p = resolve_remote_project("devtower", "~/Repos/personal/x/").unwrap();
        assert_eq!(p.path, "~/Repos/personal/x");
    }

    #[test]
    fn zed_remote_urls() {
        let home = resolve_remote_project("devtower", "~/Repos/personal/x").unwrap();
        assert_eq!(zed_remote_url(&home), "ssh://devtower/~/Repos/personal/x");
        let abs = resolve_remote_project("devtower", "/srv/project").unwrap();
        assert_eq!(zed_remote_url(&abs), "ssh://devtower/srv/project");
    }

    #[test]
    fn remote_nvim_command_quotes_the_path() {
        assert_eq!(
            remote_nvim_command("~/Repos/personal/x"),
            "cd -- ~/'Repos/personal/x' && exec nvim"
        );
        assert_eq!(
            remote_nvim_command("/srv/it's here"),
            r"cd -- '/srv/it'\''s here' && exec nvim"
        );
    }

    #[test]
    fn finds_zed_window_addresses() {
        let json = r#"[{
            "address": "0x5887e4115020", "mapped": true,
            "workspace": { "address": "31", "id": 31, "name": "31" },
            "class": "dev.zed.Zed", "title": "nix-config",
            "initialClass": "dev.zed.Zed"
        },{
            "address": "0x5887e516ef10",
            "workspace": { "address": "51", "id": 51 },
            "class": "kitty", "title": "dev.zed.Zed \"address\": x",
            "initialClass": "dev.zed.Zed"
        },{
            "address": "0xabc", "class": "dev.zed.Zed", "title": "empty project"
        }]"#;
        assert_eq!(
            zed_window_addresses(json).unwrap(),
            vec!["0x5887e4115020".to_string(), "0xabc".to_string()]
        );
        assert!(zed_window_addresses("not json").is_err());
    }

    #[test]
    fn default_editor_is_zed() {
        match parse_args(args(&[])).unwrap() {
            Mode::NixConfig { editor } => assert_eq!(editor, Editor::Zed),
            _ => panic!("expected Mode A"),
        }
    }

    #[test]
    fn path_without_new_is_rejected() {
        assert!(parse_args(args(&["/some/project"])).is_err());
        assert!(parse_args(args(&["--bogus"])).is_err());
    }

    // ── Mode B window rules ───────────────────────────────────────────

    #[test]
    fn zed_pool_rules_place_only_the_editor() {
        let lua = pool_rules_expression(4, Some("my.app"), Editor::Zed).unwrap();

        // Editor matched on class AND the escaped folder name.
        assert!(lua.contains(r"class = [==[^(dev\.zed\.Zed)$]==]"));
        assert!(lua.contains(r"title = [==[^(my\.app)$]==]"));
        assert!(lua.contains("[==[dev-layout-pool-4-editor]==]"));
        assert!(lua.contains("[==[4 silent]==]"));
        // One rule, and no trace of the old side-terminal rule.
        assert_eq!(lua.matches("hl.window_rule(").count(), 1);
        assert!(!lua.contains("devpool-term"));
        assert!(!lua.contains("-term"));
    }

    #[test]
    fn neovim_pool_rules_match_the_kitty_class_alone() {
        let lua = pool_rules_expression(5, None, Editor::Neovim).unwrap();

        // One rule, on the Kitty class; no dependency on the folder name.
        assert_eq!(lua.matches("hl.window_rule(").count(), 1);
        assert!(lua.contains("[==[^(devpool-nvim-5)$]==]"));
        assert!(lua.contains("[==[dev-layout-pool-5-editor]==]"));
        assert!(!lua.contains("title ="));
        assert!(!lua.contains("-term"));
    }

    #[test]
    fn pool_rule_retires_and_stores_the_previous_handle() {
        // The previous launch's rule on this workspace is disabled before the
        // new one is registered, and the new handle is stored under the same
        // name so the next launch can do the same.
        let lua = pool_rules_expression(4, Some("project"), Editor::Zed).unwrap();
        let retire = lua.find("old:set_enabled(false)").unwrap();
        let register = lua.find("hl.window_rule(").unwrap();
        let store = lua.find("store[name] = rule").unwrap();
        assert!(retire < register && register < store);
    }

    #[test]
    fn zed_rule_needs_a_title() {
        assert!(pool_rules_expression(4, None, Editor::Zed).is_err());
    }

    // ── Project resolution ────────────────────────────────────────────

    #[test]
    fn only_zed_needs_a_usable_folder_name() {
        // `/` is a directory with no folder name at all: nothing for Zed's
        // title rule to match, and nothing Neovim's class rule needs.
        assert!(resolve_project(Some("/"), Editor::Zed).is_err());
        let project = resolve_project(Some("/"), Editor::Neovim).unwrap();
        assert_eq!(project.path, PathBuf::from("/"));
        assert!(project.title.is_none());
    }

    #[test]
    fn zed_title_is_the_folder_name_if_utf8() {
        use std::os::unix::ffi::OsStrExt;
        assert_eq!(zed_title(Path::new("/home/me/my.app")).unwrap(), "my.app");
        assert!(zed_title(Path::new(OsStr::from_bytes(b"/home/me/caf\xe9"))).is_err());
    }

    #[test]
    fn pool_rule_expression_is_one_line() {
        for editor in [Editor::Zed, Editor::Neovim] {
            let lua = pool_rules_expression(3, Some("project"), editor).unwrap();
            assert!(!lua.contains('\n'), "{editor:?} rule text spans lines");
            assert!(lua.starts_with("(function() "));
            assert!(lua.ends_with(" end)()"));
        }
    }

    // ── hyprctl JSON scanning ─────────────────────────────────────────

    #[test]
    fn counts_clients_on_one_workspace() {
        let json = r#"[
            {"address": "0x1", "workspace": {"id": 4, "name": "4"}, "title": "a"},
            {"address": "0x2", "workspace": {"id": 5, "name": "5"}, "title": "b"},
            {"address": "0x3", "workspace": {"id": 4, "name": "4"}, "title": "c"}
        ]"#;
        assert_eq!(clients_on_workspace(json, 4).unwrap(), 2);
        assert_eq!(clients_on_workspace(json, 5).unwrap(), 1);
        assert_eq!(clients_on_workspace(json, 3).unwrap(), 0);
        assert!(clients_on_workspace("not json", 4).is_err());
    }

    #[test]
    fn reads_workspace_window_counts() {
        let json = r#"[
            {"id": 1, "name": "1", "monitorID": 0, "windows": 2},
            {"id": 3, "name": "3", "monitorID": 0, "windows": 0}
        ]"#;
        assert_eq!(parse_workspace_windows(json).unwrap(), vec![(1, 2), (3, 0)]);
    }

    // ── Quoting ───────────────────────────────────────────────────────

    #[test]
    fn re2_escape_makes_folder_names_literal() {
        assert_eq!(re2_escape("my.app"), r"my\.app");
        assert_eq!(re2_escape("[wip] (2024)"), r"\[wip\] \(2024\)");
        assert_eq!(re2_escape("café"), "café");
    }

    #[test]
    fn lua_string_refuses_what_it_cannot_embed() {
        assert_eq!(lua_string("a]]b").unwrap(), "[==[a]]b]==]");
        assert!(lua_string("x]==]y").is_err());
        assert!(lua_string("\nleading").is_err());
    }

    // ── Workspace settings ────────────────────────────────────────────

    /// A variable source built from fixed pairs. Tests go through this rather
    /// than `env::set_var`, which is process-wide and races between the
    /// parallel test threads.
    fn vars(pairs: &[(&'static str, &'static str)]) -> impl Fn(&str) -> Option<String> {
        let pairs = pairs.to_vec();
        move |name| {
            pairs
                .iter()
                .find(|(key, _)| *key == name)
                .map(|(_, value)| (*value).to_string())
        }
    }

    #[test]
    fn workspace_settings_default_when_unset_or_blank() {
        assert_eq!(
            nix_config_ws_from(&vars(&[])).unwrap(),
            DEFAULT_NIX_CONFIG_WS
        );
        assert_eq!(
            nix_config_ws_from(&vars(&[(NIX_CONFIG_WS_ENV, "  ")])).unwrap(),
            DEFAULT_NIX_CONFIG_WS
        );
        assert_eq!(
            pool_range_from(&vars(&[])).unwrap(),
            (DEFAULT_POOL_FIRST, DEFAULT_POOL_LAST)
        );
    }

    #[test]
    fn nix_config_ws_override_is_parsed_and_validated() {
        assert_eq!(
            nix_config_ws_from(&vars(&[(NIX_CONFIG_WS_ENV, " 31 ")])).unwrap(),
            31
        );
        assert!(nix_config_ws_from(&vars(&[(NIX_CONFIG_WS_ENV, "0")])).is_err());
        assert!(nix_config_ws_from(&vars(&[(NIX_CONFIG_WS_ENV, "-3")])).is_err());
        assert!(nix_config_ws_from(&vars(&[(NIX_CONFIG_WS_ENV, "two")])).is_err());
    }

    #[test]
    fn devtower_intel_overrides_give_a_valid_pool() {
        // The three values `devices/devtower-intel.lua` sets with hl.env.
        let lookup = vars(&[
            (NIX_CONFIG_WS_ENV, "31"),
            (POOL_FIRST_ENV, "32"),
            (POOL_LAST_ENV, "40"),
        ]);
        assert_eq!(nix_config_ws_from(&lookup).unwrap(), 31);
        assert_eq!(pool_range_from(&lookup).unwrap(), (32, 40));
    }

    #[test]
    fn pool_must_not_cover_the_overridden_nix_config_ws() {
        // Moving only the nix-config workspace into the default pool collides.
        assert!(pool_range_from(&vars(&[(NIX_CONFIG_WS_ENV, "4")])).is_err());
        // Moving it out of the way frees the old workspace 2 for the pool.
        assert_eq!(
            pool_range_from(&vars(&[
                (NIX_CONFIG_WS_ENV, "31"),
                (POOL_FIRST_ENV, "2"),
                (POOL_LAST_ENV, "5"),
            ]))
            .unwrap(),
            (2, 5)
        );
        // A malformed nix-config override fails the pool too, not silently.
        assert!(pool_range_from(&vars(&[(NIX_CONFIG_WS_ENV, "x")])).is_err());
    }

    #[test]
    fn pool_bounds_are_validated() {
        assert!(pool_range_from(&vars(&[(POOL_FIRST_ENV, "0")])).is_err());
        assert!(pool_range_from(&vars(&[(POOL_FIRST_ENV, "6")])).is_err());
    }
}
