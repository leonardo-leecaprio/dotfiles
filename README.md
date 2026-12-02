# dotfiles

| Path | Goes to |
|---|---|
| `herdr/config.toml` | `~/.config/herdr/config.toml` (herdr TUI) |
| `herdr/plugins/herdr-card/` | linked as a herdr plugin; `~/.config/herdr/card` points here |
| `ghostty/config.ghostty` | `~/Library/Application Support/com.mitchellh.ghostty/config.ghostty` |

## herdr agent sidebar

Each Claude or Codex agent shows as a card:

```
EDR · 2 · 3m                     workspace · tab · time in current state
Ghostty에서 이미지 붙여넣기          session title
[icon] · Claude/Opus 5.5 · medium  model · effort
idle · bg 2 · ⚑ · ctx ▰▰▱▱▱▱ 36%   state · running subagents · settled · context used
$ git push origin feat/stage1-a…   command waiting for approval (only while blocked)
───────────────────────────────
```

The Spaces panel shows state counts per workspace (`!1 ▸1 ○2 ⚑1`), and the tab
bar's right end shows used account quota: `Claude 5h 12% ↻2h11m 7d 32% ↻4d3h │ Codex …`
(`!` from 75%, `!!` from 90%, `?` not reported, `~` older than 30 minutes).

Three plugins, no changes to herdr itself:

| Plugin | Gives |
|---|---|
| [herdr-agent-inbox](https://github.com/douglascorrea/herdr-agent-inbox) | time in state, settle / unread, blocked-first order, workspace counts, inbox popup |
| [herdr-agent-usage](https://github.com/levi-qiao/herdr-agent-usage) | brand icon, Codex quota |
| `herdr-card` (here) | model, effort, context, running subagents, command awaiting approval, tab bar quota |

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

Reload Ghostty (`cmd+shift+,`) so the brand icons render.
