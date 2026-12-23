# cards.jq: everything on screen that depends on more than one session: each card's place, state and folding, the
# account's quota, the names of the tabs. card.sh cards carries out what this prints.
#   in   {snapshot, facts: {<pane id>: {branch, model, effort, plan, ask}}, quota}
#   out  pane TAB <pane id> TAB <token>=<value> TAB ...   only what has to change
#        tab TAB <tab id> TAB <name>
include "text";

{working: "◐", blocked: "×", done: "✓"} as $icon
# U+2800 looks like a space, and herdr does not trim it. In a tab name it also marks the names given here: one the
# user typed has none and stays.
| "⠀" as $blank
| . as $in
| ($in.snapshot.workspaces | map(.workspace_id)) as $order
| ($in.snapshot.workspaces | INDEX(.workspace_id)) as $spaces
| ($in.snapshot.tabs | group_by(.workspace_id) | map(to_entries[] | .value + {place: (.key + 1)}) | INDEX(.tab_id)) as $tabs
# agents that wait for an answer form the first group, whatever their workspace
| [$in.snapshot.agents[] | select(.agent == "claude" or .agent == "codex") | . + {pin: (if .agent_status == "blocked" then "0" else "1" end)}]
| (group_by(if .pin == "0" then "" else .workspace_id end)
    # the top card of a group is the most urgent one, as herdr-agent-inbox ranks them; it carries the group's name
    | map(min_by([(.workspace_id as $w | if .pin == "0" then $order | index($w) else 0 end), .tokens.rank // "9"]).pane_id)) as $heads
| (map(select(.agent == "claude")) | sort_by(.pane_id as $p | .workspace_id as $w
    | [.pin, ($order | index($w)), ($heads | index($p) == null), .tokens.rank // "9"]) | first.pane_id) as $top
| (.[]
    | . as $a
    | ($heads | index($a.pane_id) != null) as $head
    | ($in.facts[.pane_id] // {}) as $fact
    | $tabs[.tab_id] as $tab
    | $spaces[.workspace_id].label as $space
    # an idle card is its title and its last line; the rest waits until the agent works again
    | (.agent_status == "working" or .agent_status == "blocked" or .agent_status == "done") as $open
    | {
        # herdr's phone layout ignores the rows and lists this name. It calls an agent idle that finished while
        # nobody was attached
        display_agent: ((if .agent_status == "done" then "✓ " else "" end) + (.terminal_title_stripped // "")),
        card_pin: .pin,
        card_head: (if $head then "0" else "1" end),
        card_group: (if $head then "━━ " + (if .pin == "0" then "needs you" else $space | fit(24) end) + " " | . + "━" * ([32 - cols, 1] | max) else "" end),
        # herdr indents every row but a card's first by two columns, so a title that comes first brings its own
        card_title: ((if $head then "" else $blank * 2 end) + ($icon[.agent_status] // "○") + " " + (.terminal_title_stripped // .agent)),
        card_where: (if $open and ($fact.branch // "") != "" then "⎇ " + $fact.branch | line else "" end),
        card_model: (if $open and ($fact.model // "") != "" then
            (if .agent == "claude" then "\ue1a0" else "\ue1a1" end) + "  " + $fact.model + (if ($fact.effort // "") != "" then " · " + $fact.effort else "" end) | line
          else "" end),
        card_todo: (if $open and ($fact.plan // "") != "" then $fact.plan | line else "" end),
        # the last question or command of the pane, which may be long answered
        card_cmd: (if .pin == "0" and ($fact.ask // "") != "" then $fact.ask | line else "" end),
        card_quota: (if .pane_id == $top and ($in.quota // "") != "" then $in.quota | line else "" end),
        card_last: ("└ " + (if .pin == "0" then $space | fit(10)
          elif $tab.label | test("^[0-9]+($|" + $blank + ")") then "tab \($tab.place)" else $tab.label | fit(10) end))
      }
    | with_entries(select(.value != ((if .key == "display_agent" then $a.display_agent else $a.tokens[.key] end) // "")))
    | select(length > 0)
    | ["pane", $a.pane_id, (to_entries[] | .key + "=" + .value)]),
  # alerts and the tab bar only know a tab by its name: add the session title to a tab that has just its number
  (group_by(.tab_id)[]
    | select(length == 1)[0]
    | $tabs[.tab_id] as $tab
    | select($tab.label | test("^[0-9]+($|" + $blank + ")"))
    | "\($tab.place)" + $blank + ((.terminal_title_stripped // .agent) | fit(16))
    | select(. != $tab.label)
    | ["tab", $tab.tab_id, .])
| join("\t")
