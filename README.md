# dotfiles

| Path | Goes to |
|---|---|
| `herdr/config.toml` | `~/.config/herdr/config.toml` (herdr TUI) |
| `herdr/card/card.sh` | `~/.config/herdr/card/card.sh` |
| `ghostty/config.ghostty` | `~/Library/Application Support/com.mitchellh.ghostty/config.ghostty` |

## herdr agent sidebar

Each Claude or Codex agent shows as a card:

```
EDR · 2 · p3
Ghostty에서 이미지 붙여넣기
[icon] · Claude/Opus 5.5 · medium
idle · bg 2
ctx ▰▰▰▱▱▱▱▱▱▱  28%
──────────────────────
```

The tab bar's right end shows account quota: `Claude 5h 12% · 7d 32% │ Codex 7d 0%`
(used; `!` from 75%, `!!` from 90%).

- Brand icon and Codex quota come from
  [herdr-agent-usage](https://github.com/levi-qiao/herdr-agent-usage).
- `card.sh` publishes the rest as pane metadata (`$card_*` tokens).
  Claude data comes from its statusLine input; `bg N` counts running
  subagents through Claude's `SubagentStart` / `SubagentStop` hooks.

### Set up on a new machine

```sh
# 1. herdr-agent-usage
git clone https://github.com/levi-qiao/herdr-agent-usage ~/.local/src/herdr-agent-usage
(cd ~/.local/src/herdr-agent-usage && ./install.sh --agent claude,codex)
herdr integration install claude && herdr integration install codex

# 2. config and card script
mkdir -p ~/.config/herdr/card
cp herdr/config.toml ~/.config/herdr/config.toml
cp herdr/card/card.sh ~/.config/herdr/card/card.sh
cp ghostty/config.ghostty "$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty"

# 3. run card.sh in front of your own statusline (herdr-agent-usage runs this file's command)
printf '{"type":"command","command":"sh %s/.config/herdr/card/card.sh claude-statusline"}\n' "$HOME" \
  > ~/.local/state/herdr/plugins/herdr-agent-usage/claude-statusline.original.json

herdr server reload-config
```

`card.sh claude-statusline` passes its input on to `~/.claude/statusline-command.sh`.

4. Claude hooks, merged into `~/.claude/settings.json`:

```json
"SubagentStart": [{ "hooks": [{ "type": "command", "command": "sh ~/.config/herdr/card/card.sh subagent start", "timeout": 5 }] }],
"SubagentStop":  [{ "hooks": [{ "type": "command", "command": "sh ~/.config/herdr/card/card.sh subagent stop", "timeout": 5 }] }],
"SessionStart":  [{ "hooks": [{ "type": "command", "command": "sh ~/.config/herdr/card/card.sh subagent reset", "timeout": 5 }] }]
```

5. Codex hook, added to `hooks.SessionStart` in `~/.codex/hooks.json`:

```json
{ "hooks": [{ "type": "command", "command": "sh ~/.config/herdr/card/card.sh codex-session", "timeout": 5 }] }
```

Reload Ghostty (`cmd+shift+,`) so the brand icons render.
