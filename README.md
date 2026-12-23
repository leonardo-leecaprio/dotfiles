# dotfiles

| Path | Goes to |
|---|---|
| `herdr/config.toml` | `~/.config/herdr/config.toml` (herdr TUI) |
| `herdr/plugins/herdr-card/` | linked as a herdr plugin; `~/.config/herdr/card` points here |
| `herdr/agent-detection/claude.toml` | linked from `~/.config/herdr/agent-detection/claude.toml`: herdr's Claude screen rules plus one that reads running background shells as working. It shadows herdr's remote rules, so re-copy them when `herdr server agent-manifests` shows a newer remote |
| `ghostty/config.ghostty` | `~/Library/Application Support/com.mitchellh.ghostty/config.ghostty` |

## herdr agent sidebar

Each Claude or Codex agent shows as a card, grouped by workspace:

```
━━ EDR ━━━━━━━━━━━━━━━━━━━━━━━━    workspace header on its first card; the other cards open with ┄┄┄
tab 2 · 3m · ☰ 5/8                 tab · time in current state · todo step (while steps remain)
● Ghostty에서 이미지 붙여넣기        state icon · session title
⎇ feat/windivert-sni               git branch of the directory it works in
[icon] · Opus 5.5 · medium         model · effort
idle · ⚑ · ctx ▰▰▱▱▱▱ 36%          state · settled · context used (yellow 50%+, orange 75%+, red 90%+)
⏱ $ npm test · 6m                  what it has been doing for 1m+ while working: a tool, or `no output 4m`
↳ #11 WinDivert SNI b… · 12m +1    running subagents: the first one's description, how long it has run, +N more
$ git push origin feat/stage1-a…   command waiting for approval (only while blocked)
```

Inside a workspace the most urgent card comes first (blocked, then done, working, idle), as
herdr-agent-inbox ranks them. Its Inbox view sorts across workspaces, so `card.sh group` sets a
view that groups by workspace first, on every statusline refresh and agent state change.

A Claude agent whose turn has ended still shows `working` while its background subagents run;
an approval dialog still shows `blocked`. When the last subagent finishes, card.sh shows a
`Subagents done · tab 2` notification naming it, and when every step of the todo list is completed,
a `Plan done · tab 2` notification naming the last step. A Claude turn that ends with no subagent or
background shell still running shows `Claude done: <title>`. These are OSC 9 desktop notifications written to each terminal attached to
herdr, so they reach Ghostty over SSH too; herdr's own toast uses OSC 99, which Ghostty ignores.

The activity row never calls a session stalled, since a long build or test is normal. It names the tool the main agent
runs (its subagents' tools are left out), or, with no tool running, how long the transcript has
been silent for 3m+, which can be long thinking or a hung API call.

The Spaces panel shows this Mac's load on top, then state counts per workspace (`!1 ▸1 ○2 ⚑1`), its
branch and every linked worktree of its repo:

```
cpu 78% · mem 72% · 158G free      CPU · memory used, as Activity Monitor counts it · free disk
  ● EDR · ▸2 ○1 · ▸11m
  main · 587 behind origin         GitHub's main has 587 commits this folder lacks; `22 to push` is the reverse
  ● feat/windivert-sni             in use: a pane, a Claude session or its subagent is in it
  ○ feat/block-notification-hel…   not merged yet, or no commit of its own yet
  ✓ feat/signed-policy             its commits are in the main checkout's HEAD or origin/HEAD
┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄       the next workspace
  ● TLR · ▸3 · ▸1h40m
```

CPU turns yellow at 90%. Memory turns yellow or red when macOS reports memory pressure, whatever the
percentage, because macOS fills memory on purpose. Free disk turns yellow under 60 GB and red under
40 GB; a `Disk low: 39G free` notification then shows once, and not again until 60 GB are free.

herdr runs `card.sh usage` every 10 s through a `tab_bar_right` entry in `config.toml` that prints
nothing; if it stops, the row disappears within 30 s. `behind origin` and `to push` are as of the last
`git fetch`. A checkout nobody pulls, because the work happens in worktrees, stays behind; that is
harmless.

When Claude's 5h or 7d
quota passes 90%, the card adds a red `quota 7d 93% ↻4d3h` row.

Three plugins, no changes to herdr itself:

| Plugin | Gives |
|---|---|
| [herdr-agent-inbox](https://github.com/douglascorrea/herdr-agent-inbox) | time in state, settle / unread, blocked-first order, workspace counts, inbox popup |
| [herdr-agent-usage](https://github.com/levi-qiao/herdr-agent-usage) | icon font, Codex context |
| `herdr-card` (here) | brand icon, tab label, model, effort, context, running subagents, todo marker and popup, command awaiting approval, 90%+ quota alarm, worktree rows, commits behind origin and to push, CPU / memory / free disk |

`herdr-card` reads what only the agent knows: Claude's statusLine input (model, effort,
context, quota), the session transcript (background subagents launched and not yet reported back,
and the todo list replayed from the Claude app's `update_plan` calls)
and Claude hooks (approvals). While subagents run it holds the pane at `working` with
`herdr pane report-agent` and releases it when they finish or a dialog appears. Its `configure` action adds the
hooks with `|| true`, so a broken script never blocks Claude; `uninstall` removes them.

Keys: `prefix+t` todo list of the focused agent (opens under it, any key closes), `prefix+m` settle, `prefix+shift+m` mark unread, `prefix+i` inbox popup,
`prefix+g` go to any agent.

### Set up on a new machine

Do these steps first:

- Clone this repo to `~/dotfiles`. The commands below use that path.
- Install Claude Code and Codex, and start each once, so that `~/.claude` and `~/.codex` exist. `herdr integration install` stops when the folder is missing.
- Install Rust with [rustup](https://rustup.rs). herdr-agent-usage builds with Rust 1.95, and Homebrew's `rust` 1.86 fails to build it.
- Open Ghostty once, so that it creates its config folder.

Run the commands in a herdr pane. The `configure` action needs a running herdr server.

```sh
# 1. herdr's own hooks. They create ~/.claude/settings.json and ~/.codex/hooks.json.
#    Without these files, configure stops or skips Codex.
herdr integration install claude && herdr integration install codex

# 2. herdr-card before herdr-agent-usage, so that herdr-agent-usage wraps its statusline.
#    plugin link creates ~/.config/herdr, which ln needs.
herdr plugin link ~/dotfiles/herdr/plugins/herdr-card
ln -s ~/dotfiles/herdr/plugins/herdr-card ~/.config/herdr/card
herdr plugin action invoke configure --plugin herdr-card

# 3. the other two plugins
git clone https://github.com/levi-qiao/herdr-agent-usage ~/.local/src/herdr-agent-usage
(cd ~/.local/src/herdr-agent-usage && ./install.sh --agent claude,codex)
herdr plugin install douglascorrea/herdr-agent-inbox --yes

# 4. config last (the plugin installs above rewrite parts of it)
cp ~/dotfiles/herdr/config.toml ~/.config/herdr/config.toml
cp ~/dotfiles/ghostty/config.ghostty "$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty"
herdr server reload-config

# 5. Claude screen rules
mkdir -p ~/.config/herdr/agent-detection
ln -s ~/dotfiles/herdr/agent-detection/claude.toml ~/.config/herdr/agent-detection/claude.toml
herdr server reload-agent-manifests
```

The height of the Agents panel is not in `config.toml`. Drag the line between Spaces and Agents;
herdr saves it in `~/.local/state/herdr/client-shell/`.

herdr-agent-usage writes `font-codepoint-map = U+E1A0-U+E1B6="Herdr Agent Icons Max"` into the
Ghostty config. Ghostty keeps those quotes as part of the font name, finds no such font, and
falls back to another font (D2Coding draws ⑮ ⑯ there). `ghostty/config.ghostty` here has the
quotes removed; after a plugin reinstall, remove them again and reload Ghostty.
