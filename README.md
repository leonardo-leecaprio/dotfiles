# dotfiles

| Path | Goes to |
|---|---|
| `herdr/config.toml` | `~/.config/herdr/config.toml` (herdr TUI) |
| `herdr/plugins/herdr-card/` | linked as a herdr plugin; `~/.config/herdr/card` points here |
| `ghostty/config.ghostty` | `~/Library/Application Support/com.mitchellh.ghostty/config.ghostty` |

## herdr agent sidebar

Each Claude or Codex agent shows as a card:

```
EDR · tab 2 · 3m                 workspace · tab · time in current state
Ghostty에서 이미지 붙여넣기          session title
[icon] · Claude/Opus 5.5 · medium  model · effort
idle · bg 2 · ⚑ · ctx ▰▰▱▱▱▱ 36%   state · running subagents · settled · context used
$ git push origin feat/stage1-a…   command waiting for approval (only while blocked)
───────────────────────────────
```

The Spaces panel shows state counts per workspace (`!1 ▸1 ○2 ⚑1`) and used account quota
per provider, coloured like the card meters:

```
[icon] · Claude
5h ▰▰▰▰▱ 82% ↻1h20m        peach from 75%, red from 90%
7d ▰▰▰▰▰ 93% ↻4d3h
```

`?` means the provider did not report that window; `~` after the name means the data is
older than 30 minutes.

Three plugins, no changes to herdr itself:

| Plugin | Gives |
|---|---|
| [herdr-agent-inbox](https://github.com/douglascorrea/herdr-agent-inbox) | time in state, settle / unread, blocked-first order, workspace counts, inbox popup |
| [herdr-agent-usage](https://github.com/levi-qiao/herdr-agent-usage) | icon font, Codex quota |
| `herdr-card` (here) | brand icon, tab label, model, effort, context, running subagents, command awaiting approval, quota |

`herdr-card` reads what only the agent knows: Claude's statusLine input (model, effort,
context, quota) and Claude hooks (subagents, approvals). Its `configure` action adds the
hooks with `|| true`, so a broken script never blocks Claude; `uninstall` removes them.

Keys: `prefix+m` settle, `prefix+shift+m` mark unread, `prefix+i` inbox popup,
`prefix+g` go to any agent.

### Set up on a new machine

```sh
# 1. herdr-card first, so herdr-agent-usage wraps its statusline
ln -s ~/dotfiles/herdr/plugins/herdr-card ~/.config/herdr/card
herdr plugin link ~/dotfiles/herdr/plugins/herdr-card
herdr plugin action invoke configure --plugin herdr-card

# 2. the other two plugins
git clone https://github.com/levi-qiao/herdr-agent-usage ~/.local/src/herdr-agent-usage
(cd ~/.local/src/herdr-agent-usage && ./install.sh --agent claude,codex)
herdr integration install claude && herdr integration install codex
herdr plugin install douglascorrea/herdr-agent-inbox --yes

# 3. config last (the plugin installs above rewrite parts of it)
cp herdr/config.toml ~/.config/herdr/config.toml
cp ghostty/config.ghostty "$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty"
herdr server reload-config
```

Quit and reopen Ghostty after installing herdr-agent-usage: a running Ghostty does not pick up
the newly installed icon font, and shows a stand-in glyph such as ⑮ instead.
