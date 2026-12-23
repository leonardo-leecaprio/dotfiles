# cards.jq: the rows of every agent card that depend on more than one session: its place in the group, its state,
# the account's quota. card.sh cards publishes what this prints.
#   in   {snapshot, facts: {<pane id>: {branch, model, effort, plan}}, quota}
#   out  one line per pane whose tokens have to change: <pane id> TAB <token>=<value> TAB ...
include "text";

{working: "◐", blocked: "×", done: "✓"} as $icon
| . as $in
| ($in.snapshot.workspaces | map(.workspace_id)) as $order
| ($in.snapshot.workspaces | INDEX(.workspace_id)) as $spaces
| ($in.snapshot.tabs | INDEX(.tab_id)) as $tabs
| [$in.snapshot.agents[] | select(.agent == "claude" or .agent == "codex")]
# the top card of a group is the most urgent one, as herdr-agent-inbox ranks them; it carries the group's name
| (group_by(.workspace_id) | map(min_by(.tokens.rank // "9").pane_id)) as $heads
| (map(select(.agent == "claude")) | sort_by(.pane_id as $p | .workspace_id as $w
    | [($order | index($w)), ($heads | index($p) == null), .tokens.rank // "9"]) | first.pane_id) as $top
| .[]
| . as $a
| ($heads | index($a.pane_id) != null) as $head
| ($in.facts[.pane_id] // {}) as $fact
| ($tabs[.tab_id].label // "") as $tab
# an idle card is its title and its last line; the rest waits until the agent works again
| (.agent_status == "working" or .agent_status == "blocked" or .agent_status == "done") as $open
| {
    # herdr's phone layout ignores the rows and lists this name
    display_agent: (.terminal_title_stripped // ""),
    card_head: (if $head then "0" else "1" end),
    card_group: (if $head then "━━ " + ($spaces[.workspace_id].label | fit(24)) + " " | . + "━" * ([32 - cols, 1] | max) else "" end),
    # herdr indents every row but a card's first by two columns, so a title that comes first brings its own
    # (U+2800 is blank, and herdr does not trim it)
    card_title: ((if $head then "" else "⠀⠀" end) + ($icon[.agent_status] // "○") + " " + (.terminal_title_stripped // .agent)),
    card_where: (if $open and ($fact.branch // "") != "" then "⎇ " + $fact.branch | line else "" end),
    card_model: (if $open and ($fact.model // "") != "" then
        (if .agent == "claude" then "\ue1a0" else "\ue1a1" end) + "  " + $fact.model + (if ($fact.effort // "") != "" then " · " + $fact.effort else "" end) | line
      else "" end),
    card_todo: (if $open and ($fact.plan // "") != "" then $fact.plan | line else "" end),
    card_quota: (if .pane_id == $top and ($in.quota // "") != "" then $in.quota | line else "" end),
    card_last: ("└ " + (if $tab | test("^[0-9]+$") then "tab " + $tab else $tab | fit(10) end))
  }
| with_entries(select(.value != ((if .key == "display_agent" then $a.display_agent else $a.tokens[.key] end) // "")))
| select(length > 0)
| [$a.pane_id, (to_entries[] | .key + "=" + .value)] | join("\t")
