# dotfiles

| Path | Goes to |
|---|---|
| `herdr/config.toml` | `~/.config/herdr/config.toml` (herdr TUI) |
| `herdr/plugins/herdr-card/` | linked as a herdr plugin; `~/.config/herdr/card` points here |
| `herdr/agent-detection/claude.toml` | linked from `~/.config/herdr/agent-detection/claude.toml`: herdr's Claude screen rules plus one that reads running background shells as working. It shadows herdr's remote rules, so re-copy them when `herdr server agent-manifests` shows a newer remote |
| `herdr/bin/herdr` | linked from `~/.local/bin/herdr`, before the real one on PATH: refuses a script that would close a running agent |
| `herdr/local.herdr-server.plist` | `~/Library/LaunchAgents/` (herdr at login) |
| `ghostty/config.ghostty` | `~/Library/Application Support/com.mitchellh.ghostty/config.ghostty` |
| `ghostty/remote-fonts.sh` | run on a computer that attaches over ssh: copies the fonts, the font map and the look to it, and adds the commands `mini` and `minipaste` |

## herdr agent sidebar

Each Claude or Codex agent shows as a card. Working and finished agents are grouped by workspace:

```
── EDR 2 ─────────────────────   workspace and its number of cards, on its most urgent card
  ⠋ Ghostty에서 이미지 붙여넣기     state and session title: ⠋ working (it turns), × blocked (red), ✓ done (green), ○ idle
  │ $ git push origin feat/sta…   what waits for approval, a command or a tool (`Edit ~/x/y.rs`, `github: create_pr`), or
                                  `? …` for a question, in up to four rows, the later ones two columns in (only while blocked)
  │ ⌥ feat/windivert-sni          git branch of the directory it works in, unless main (Spaces shows it) or named above
  │ [icon] · Opus 5.6 · high      brand icon in its colour (Claude orange, Codex ink) · model · effort, or a violet
                                  `ultracode` in its place while that mode is on
  │ ≡ 5/8 테스트를 병렬로 실행       step of the todo list
  │ ◷ Run the tests · 6m ↳2 &1    what it does: a tool it has run for 1m+, else its first running subagent
                                  (`↳ #11 WinDivert SNI … · 12m +1`), else a background shell (`& npm run build · 2m`);
                                  ↳2 and &1 count the subagents and shells that run beside it; `◷ no output · 4m` when
                                  nothing has run or come back for 3m+, `! no output · 12m` in orange from 10m;
                                  teal when it names a subagent or a background shell
  └ 3m · ctx 36% ▰▰▱▱▱           its workspace, outside a workspace group · time in this state ·
                                  context used: blue from 50%, orange from 75%, bold dark orange from 90%
  ✓ CI 캐시 고치기                 a finished card that nobody has opened yet; when its turn ended with a question,
  │ PR을 지금 열까요?              that question, in up to two rows: it waits for an answer, though herdr calls it done
  ○ 매뉴얼 작성                    an idle card folds to one row: its title, and under `at rest` its workspace; with a context
                                  of 75%+ it keeps its last row
```

An agent that waits for an answer moves to the top of the panel, under `━━ needs you ━━━`, whatever its workspace.
Then come the workspaces. In each, a finished agent nobody has looked at yet is on top, until you open it or settle it
(`prefix+m`); so is one you marked unread (`prefix+shift+m`), with a blue `●`. The working ones follow, then the idle ones. Last, under
`── at rest ──`, comes every agent that is idle and was not used for two days (the last write to its Claude transcript;
for Codex its time in state), or that you settled, with its workspace on its row. When the cards do not fit, the lowest ones are cut off.
herdr-agent-inbox sorts by urgency across workspaces, so `card.sh cards` sets a view with this order on every
refresh. Its label, at the right of the `agents` head, is the number of agents (`9 total`), and each group's header
counts its cards (`━━ needs you 2 ━━`): a total larger than the cards in sight means some are further down. herdr
draws the label in one colour, so the counts that need their colours are on the group headers.

The marks are those of GitHub's checks, which most people read at a glance: a red `×` waits for you, a green `✓`
has finished, a turning `⠋` is at work, a grey `○` is at rest. A blue `●` on a
card is an agent marked unread.

A tab that has only its number gets the session title after it, `3 매뉴얼 작성`, because herdr's alerts and tab bar
know an agent by its tab. A name typed by hand stays. On a phone-sized terminal herdr draws its own list instead
of the cards; it shows the title too, or what a waiting agent asks.

The activity row never calls a session stalled, since a long build or test is normal. It names the tool the main agent
runs (its subagents' tools are left out), or, with no tool, subagent or shell running, how long the transcript has
been silent for 3m+, which can be long thinking or a hung API call.

`herdr-card` reads what only the agent knows: Claude's statusLine input (model, effort, context), the
session transcript (background subagents launched and not yet reported back, and the todo list replayed from
Claude Code's `TaskCreate` and `TaskUpdate`, its older `TodoWrite`, or the Claude app's `update_plan`) and Claude's hooks (the tool at work, the command or question that waits). Each
session records its own facts in `~/.local/state/herdr-card/`; `cards.jq` turns them and one herdr snapshot into
every card. The `configure` action adds the hooks with `|| true`, so a broken script never blocks Claude;
`uninstall` removes them.

### Alerts

herdr alone decides when to alert: `[ui.toast] delivery = "terminal"` sends one desktop notification when an agent
stops or waits for an answer. herdr reads the whole Claude screen, so an agent whose turn has ended still counts
as `working` while its subagents, workflows, monitors or background shells run, and one job gives one alert. herdr
writes OSC 9, which Ghostty shows on every attached terminal, over ssh too; Ghostty hides it while its window is
focused. `card.sh` sends only `Disk low`, through `herdr notification show`. `~/.claude/stop-notify.sh`,
`input-notify.sh` and the chime stay silent inside herdr.

Clicking Ghostty's notification only brings Ghostty forward. On a computer that attaches with `mini` and has
`terminal-notifier` (`brew install terminal-notifier`, then allow its notifications in System Settings >
Notifications), a click also opens the agent the alert is about. `card.sh alert` writes a line per stop or wait,
by the rules of herdr's own toast (still so a second later, and not for the pane in focus), to
`~/.local/state/herdr-card/alerts`. `mini` follows that file over a second ssh connection and shows each line with
`terminal-notifier`; a click brings Ghostty forward and runs `herdr agent focus` on that agent. With Ghostty in front
it shows none, as Ghostty does. `remote-fonts.sh` turns Ghostty's own notifications off on such a computer
(`desktop-notifications = false`), so an alert comes once. At the Mac that runs herdr, Ghostty's notifications stay.

The iPhone gets an alert too, but only when nobody is at a terminal: `card.sh phone` waits until all attached
terminals have been untouched for 3 minutes and sends one alert per stretch of work, with the session title and,
when an agent waits, its command or question. It goes through the [Bark](https://github.com/Finb/Bark) app,
encrypted here (AES-256), so Bark's server and Apple cannot read it. An alert that could not be sent leaves a line
in `~/.local/state/herdr-card/phone-failed`. Alerts are off until the phone is paired:

1. Install Bark on the iPhone, open it and allow notifications. Tap the arrow beside Copy under the example and choose
   "Copy Address and Key".
2. On the Mac that runs herdr, in a shell of its own and not inside Claude, run
   `sh ~/.config/herdr/card/card.sh phone-setup 'https://api.day.app/<key>'` with that address. The quotes matter to zsh.
3. In Bark open "Encryption Settings", enter the Algorithm, Mode, Padding and Key it prints, and tap Done. Then press
   Enter in the shell for a test alert. Every run of `phone-setup` makes a new key.

Delete `~/.config/herdr/phone` to stop.

### Spaces panel

The panel shows each workspace with its agents that wait for you (red `×1`), have finished (green `✓1`) or are at
work (yellow `⠋2`, and the mark turns), each count in its own colour, and its branch, on one row; agents at rest are not counted there. Under it come the linked worktrees of its
repo that are in use, by name. The others are counted, or named when only one is left. A worktree open as a
workspace of its own shows under its repo's workspace instead:

```
[chip] 43% · [bar] 58% · [disk] 92G   CPU · memory used, as Activity Monitor counts it · free disk
───────────────────────────────
EDR · ×1 · ⠋2 · main ↑22 ↓587      its branch: 22 commits to push, and 587 on GitHub's main that this folder lacks
  ● feat/windivert-sni             in use: a pane, a Claude session or its subagent is in it
  +8 more · ✓2 · ctrl+b /          the other worktrees; 2 are merged, their commits in the main checkout's HEAD or
                                   origin/HEAD. A lone one shows by name: ✓ merged, ○ not merged or no commit yet
TLR · ⠋3 · main
```

The `↑` and `↓` counts are herdr's own and are as of the last `git fetch`. A checkout nobody pulls, because the work
happens in worktrees, stays behind; that is harmless.

herdr has no panel of its own for this Mac's usage, so it is a workspace of its own named `mac`, first in the list,
which `card.sh mac-space` makes. Close or rename it, and the usage is gone. The icons are in the Nerd Font that Ghostty brings along. CPU turns orange at 90%. Memory turns orange or red when
macOS reports memory pressure, whatever the percentage, because macOS fills memory on purpose. Free disk turns orange
under 60 GB and red under 40 GB; a `Disk low: 39G free` notification then shows once, and not again until 60 GB are
free.

The tab `board` of that workspace is the agent board (`board.py`): every agent as a card under Idle, Working, Needs you
or Done, after [herdr-agent-board](https://herdr.dev/layouts/Jameson13B/herdr-agent-board/), which needs the desktop
app. A finished agent that closed its turn with a question is under Needs you here, though the sidebar has it under
finished. A click on a card, or its number, goes to the agent; the wheel scrolls a column. herdr opens a workspace at the tab
last used there, so keep other work out of `mac`. Ctrl+C ends the board, and `sh ~/.config/herdr/card/card.sh board`
starts it again, as herdr's start does while the tab exists.

herdr runs `card.sh usage` every 10 s through a `tab_bar_right` entry in `config.toml` that prints nothing; it
refreshes the cards and Spaces. If it stops, the usage disappears within 30 s. It is not in the tab bar, because herdr
drops everything at the right of a tab bar that is full of tabs.

### Plugins

Four plugins, no changes to herdr itself:

| Plugin | Gives |
|---|---|
| [herdr-agent-inbox](https://github.com/douglascorrea/herdr-agent-inbox) | time in state, settle / unread, blocked-first order, inbox popup |
| [herdr-agent-usage](https://github.com/levi-qiao/herdr-agent-usage) | icon font |
| [Heeler](https://github.com/ZingerLittleBee/Heeler) | read and answer the agents from the iPhone |
| `herdr-card` (here) | the turning mark, brand icon, tab label, model, effort, context, running subagents, todo row and list, command awaiting approval, worktree rows, CPU / memory / free disk |

`card.sh spin` turns the mark in front of each working title: every 0.4 s it sends herdr one request per working
card, straight to its socket with `nc` (about 2 ms of CPU each, measured), so six working cards cost about 3% of one
core. herdr reads one request per connection, so the requests cannot be batched. herdr's plugin start launches it,
and `card.sh usage` starts it again within 10 s if it stops. If herdr-spinner is left from an earlier setup, remove it:
`herdr plugin uninstall hasuwini77.spinner`.

Heeler gives the paired phone a full SSH login: its key is a line in `~/.ssh/authorized_keys`. Leave "Agent
Notifications" off under Settings > Notifications in Heeler, as it is after installing: those alerts also come while
somebody works over SSH. `card.sh phone` sends the alerts.

### Look

The look is Hanji Light: `[theme.custom]` and the row colours in `herdr/config.toml`, and the block between
`BEGIN look` and `END look` in `ghostty/config.ghostty`. A Claude session keeps the text colours of the
terminal it started in, so sessions from a dark one write white; `minimum-contrast` turns that black. Pick
`/theme` in such a session, or restart it, for the right colours.

### Keys

`prefix` is Ctrl+B: press it, let go, then press the key.

| Key | Does |
|---|---|
| `prefix+shift+1..9` | go to the n-th card from the top; the first is the one that waits for you, when any does |
| `prefix+g` | go to any agent |
| `prefix+.`, `prefix+,` | go to the next or the previous card, past the ninth too |
| `prefix+o` | go to the agent of the alert on screen |
| `prefix+t` | todo list of the focused agent, opened under it; any key closes it. Done steps fold into one line when the list is longer than the pane. A session that never made a todo list has none |
| `prefix+/` | every worktree of the workspace in focus, which Spaces counts as `+8 more`, in a popup; any key closes it |
| `prefix+m`, `prefix+shift+m` | settle the agent, mark it unread |
| `prefix+i` | inbox popup |

### Over ssh

- `mini`, on a computer set up with `ghostty/remote-fonts.sh`, attaches to herdr and attaches again within half a
  minute after the link was lost (sleep, another Wi-Fi). With `terminal-notifier` there, it also shows the alerts that
  open their agent when clicked (see Alerts). Plain `ssh` without keepalive can sit on a frozen screen for
  two hours, and leaves mouse codes at the prompt.
- An image cannot be pasted through ssh. `minipaste`, typed in another window of that computer, sends the image on its
  clipboard to this Mac and puts the path there on the clipboard; pasted into Claude, the path becomes the image.
- An alert sent while the link is down is not repeated on that computer; the card still shows `✓` or `×`. Only a
  paired iPhone gets the alert.
- `herdr --remote` leaves no terminal on this Mac, so `card.sh phone` takes you for away and alerts the phone while
  you type. mosh drops the alerts of herdr. Stay with `mini`.
- A link under Ctrl+click opens in the browser of the Mac that runs herdr. Cmd+Shift+click opens it where you sit.
- In Hangul mode the key after Ctrl+B does nothing over ssh. Switch to the English layout first; shifted digits and
  punctuation work in both. At this Mac's own screen herdr switches the layout for that key and back
  (`switch_ascii_input_source_in_prefix`).
- Two attached windows of different size share one size, that of the window used last. If the agents look narrow,
  press any key. One agent that stays at phone width was open in Heeler: open a
  new tab, find its id with `herdr agent list`, run `herdr agent attach <id> --takeover` and close that tab.
- `herdr/local.herdr-server.plist` starts the herdr server at login:
  `cp ~/dotfiles/herdr/local.herdr-server.plist ~/Library/LaunchAgents/`. Without it nothing runs after a reboot
  until somebody types `herdr`. A server that is first started over ssh may not read the login keychain, where
  Claude keeps its credentials, and hands `SSH_CONNECTION` to its panes. Plannotator then listens on every network
  interface without a login; `PLANNOTATOR_REMOTE=0` prevents that. Logging out of this Mac would probably stop a
  server started at login.
- When the iPhone is the first to start herdr, Korean breaks in the shells (Heeler sets `LC_ALL=C`). Start it from a
  computer instead.
- With FileVault on, somebody has to log in at this Mac after a reboot before Tailscale is up. Turn on "Launch
  Tailscale at login" in the Tailscale app.

### Set up on a new machine

Do these steps first:

- Clone this repo to `~/dotfiles`. The commands below use that path.
- Install Claude Code and Codex, and start each once, so that `~/.claude` and `~/.codex` exist. `herdr integration install` stops when the folder is missing.
- Install Rust with [rustup](https://rustup.rs). herdr-agent-usage builds with Rust 1.95, and Homebrew's `rust` 1.86 fails to build it.
- Open Ghostty once, so that it creates its config folder.
- With Homebrew, install `herdr` ([0.9.5](https://herdr.dev) here), `jq` and `font-d2coding` (a cask; the
  terminal font, which `ghostty/remote-fonts.sh` copies from here). herdr's own installer would put herdr where
  `herdr/bin/herdr` belongs.
- Turn on System Settings > General > Sharing > Remote Login. `mini`, `remote-fonts.sh` and Heeler connect over ssh.

Run the commands in a herdr pane. The `configure` action needs a running herdr server.

```sh
# 1. the hooks of herdr itself. They create ~/.claude/settings.json and ~/.codex/hooks.json.
#    Without these files, configure stops or skips Codex.
herdr integration install claude && herdr integration install codex

# 2. herdr-card before herdr-agent-usage, so that herdr-agent-usage wraps its statusline.
#    plugin link creates ~/.config/herdr, which ln needs.
herdr plugin link ~/dotfiles/herdr/plugins/herdr-card
ln -s ~/dotfiles/herdr/plugins/herdr-card ~/.config/herdr/card
herdr plugin action invoke configure --plugin herdr-card
mkdir -p ~/.local/bin && ln -s ~/dotfiles/herdr/bin/herdr ~/.local/bin/herdr

# 3. the other plugins
git clone https://github.com/levi-qiao/herdr-agent-usage ~/.local/src/herdr-agent-usage
(cd ~/.local/src/herdr-agent-usage && ./install.sh --agent claude,codex)
herdr plugin install douglascorrea/herdr-agent-inbox --yes
# at the commit that was read before installing
herdr plugin install ZingerLittleBee/Heeler --ref 63db479e402b0abfb9e7f47e7eb52c1912094796 --yes
# open "Scan to Pair" in the Heeler app first: the code lasts 2 minutes. In a window of at least 110x40: tick the 100.x (Tailscale) address with Space, press Enter, scan the QR code in
# the Heeler app. Only the ticked addresses go to the phone, and the Wi-Fi one that is ticked works at home only.
# The 100.x address works only while the Tailscale app is connected on the iPhone.
herdr plugin action invoke heeler.pair

# 4. config last (the plugin installs above rewrite parts of it)
cp ~/dotfiles/herdr/config.toml ~/.config/herdr/config.toml
cp ~/dotfiles/ghostty/config.ghostty "$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty"
herdr server reload-config

# 5. the workspace that shows this Mac's usage on top of Spaces, with the agent board in it
sh ~/.config/herdr/card/card.sh mac-space

# 6. Claude screen rules
mkdir -p ~/.config/herdr/agent-detection
ln -s ~/dotfiles/herdr/agent-detection/claude.toml ~/.config/herdr/agent-detection/claude.toml
herdr server reload-agent-manifests
```

Then quit Ghostty with Cmd+Q and open it again; the agents keep running. In a new shell, `ls -l "$(command -v herdr)"`
must point to `dotfiles/herdr/bin/herdr`. If it does not, put `export PATH="$HOME/.local/bin:$PATH"` at the end of
`~/.zshrc`.

After a `git pull` on the Mac that runs herdr, run step 4 again, and link herdr-card again in case its
`herdr-plugin.toml` changed (linking twice is harmless): `herdr plugin link ~/dotfiles/herdr/plugins/herdr-card`.
The cards pick up `card.sh` and `cards.jq` by themselves.

A computer that attaches over ssh draws herdr with its own fonts. Without these it shows the brand icons as
Chinese characters or ⑮ ⑯, and Hangul in a serif font. Run this there, with the address used for ssh, then quit
and reopen Ghostty. `mini` can only attach again by itself when ssh logs in with a key. If ssh asks for a password,
run `ssh-keygen -t ed25519` (Enter at each question; skip it if `~/.ssh/id_ed25519` exists) and then
`ssh-copy-id <user@host>` once, before the command below. For alerts that open their agent when clicked, run
`brew install terminal-notifier` there first. Replace `<user@host>`, brackets included, with that address.

```sh
ssh <user@host> cat dotfiles/ghostty/remote-fonts.sh > /tmp/remote-fonts.sh && sh /tmp/remote-fonts.sh <user@host>
```

If Korean turns into unrelated characters in one long-lived tab only, that is a Ghostty 1.4.0 bug: press Cmd+=
and then Cmd+0 there.

The height of the Agents panel is not in `config.toml`. Drag the line between Spaces and Agents
up until the last worktree row just fits, which leaves the most room for cards; herdr saves it in `~/.local/state/herdr/client-shell/`.

herdr-agent-usage writes `font-codepoint-map = U+E1A0-U+E1B6="Herdr Agent Icons Max"` into the
Ghostty config. Ghostty keeps those quotes as part of the font name, finds no such font, and
falls back to another font (D2Coding draws ⑮ ⑯ there). `ghostty/config.ghostty` here has the
quotes removed; after a plugin reinstall, remove them again and reload Ghostty.

### Lab

To see a change to the cards before it reaches the Mac that runs herdr, run `sh herdr/lab/lab.sh`. It starts a
throwaway herdr with this checkout's `config.toml` and `herdr-card`, fills it with the made-up agents in
`herdr/lab/scene.tsv`, and attaches to it in a detached tmux. `sh herdr/lab/lab.sh shot <name>` saves the screen
as text, and as a PNG when Google Chrome is installed. The lab has its own HOME and socket under
`/tmp/herdr-lab-<uid>`, so it never reaches the live server, its config or `~/.claude`. It needs `tmux`
(`brew install tmux`). `sh herdr/lab/lab.sh stop` ends it.
