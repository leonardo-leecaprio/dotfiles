# cards.jq: everything on screen that depends on more than one session: each card's place, state and folding,
# the agents per state of a workspace, the names of the tabs. card.sh cards carries out what this prints.
#   in   {snapshot, facts: {<pane id>: {branch, model, effort, plan, ask}}}
#   out  view TAB <label>                                   the totals for the head of the Agents panel, every run
#        spin TAB <pane id> TAB <request>                    per working card, every run: the request that sets its
#                                                            title, with @F@ where card.sh spin puts the turning mark
#        pane TAB <pane id> TAB <token>=<value> TAB ...   only what has to change
#        workspace TAB <workspace id> TAB card_count=<agents per state>
#        tab TAB <tab id> TAB <name>
include "card-text";

{working: "◐", blocked: "×", done: "✓"} as $icon
# the agents per state in the marks of the cards, the most urgent first; ● and ⚑ are an idle agent marked unread or
# settled by hand
| def marks: (map($icon[.agent_status] // .tokens.flag // "○") | group_by(.) | map({(.[0]): length}) | add // {}) as $n
    | [("×", "✓", "●", "◐", "○", "⚑") | select($n[.]) | . + ($n[.] | tostring)] | join(" ");
# U+2800 looks like a space, and herdr does not trim it. In a tab name it also marks the names given here: one the
# user typed has none and stays.
"⠀" as $blank
| . as $in
| ($in.snapshot.workspaces | map(.workspace_id)) as $order
| ($in.snapshot.workspaces | INDEX(.workspace_id)) as $spaces
| ($in.snapshot.tabs | group_by(.workspace_id) | map(to_entries[] | .value + {place: (.key + 1)}) | INDEX(.tab_id)) as $tabs
# the groups, top to bottom: agents that wait for an answer, finished ones nobody has looked at or settled (or that
# were marked unread, ●), the
# working ones by workspace, then all at rest, idle before settled. When the cards do not fit, the ones that need
# nothing are the ones cut off
| [$in.snapshot.agents[] | select(.agent == "claude" or .agent == "codex")
    | . + {pin: (if .agent_status == "blocked" then "0" elif .agent_status == "working" then "2" elif .tokens.flag == "⚑" then "4"
        elif .agent_status == "done" or .tokens.flag == "●" then "1" else "3" end)}]
| (group_by(if .pin == "2" then .workspace_id elif .pin > "2" then "rest" else .pin end)
    # the top card of a group is the most urgent one, as herdr-agent-inbox ranks them; it carries the group's name
    | map(min_by([.pin, (.workspace_id as $w | if .pin == "2" then 0 else $order | index($w) end), .tokens.rank // "9"]).pane_id)) as $heads
# a total above cards that do not all fit says that some are below
| ["view", ($in.snapshot.agents | marks | if . == "" then "by space" else . end)],
  (.[]
    | . as $a
    | ($heads | index($a.pane_id) != null) as $head
    | ($in.facts[.pane_id] // {}) as $fact
    # an agent between tabs may come without one; it must not stop every other card
    | ($tabs[.tab_id // ""] // {label: ""}) as $tab
    | ($spaces[.workspace_id // ""].label // "") as $space
    # a card at rest is its title and its last line; the rest waits until the agent works again
    | (.agent_status == "working" or .agent_status == "blocked") as $open
    | (if $head then "" else $blank * 2 end) as $indent
    | (.terminal_title_stripped // .agent) as $title
    # what the agent asks, in up to four rows. The file keeps the last question of the pane, which may be long answered
    | (if .pin == "0" and .agent == "claude" then $fact.ask // "" else "" end) as $ask
    | ($ask | if . == "" then [] else rows(4) | map(line) end) as $lines
    | {
        # herdr's phone layout ignores the rows and lists this name after the tab and the state. It calls an agent
        # idle that finished while nobody was attached
        display_agent: (if $ask != "" then $ask else (if .agent_status == "done" then "✓ " else "" end) + (.terminal_title_stripped // .agent) end),
        card_pin: .pin,
        card_head: (if $head then "0" else "1" end),
        # only the group that waits has a heavy line
        card_group: (if $head then {"0": ["━", "needs you"], "1": ["─", "finished"], "3": ["─", "at rest"], "4": ["─", "at rest"]}[.pin] // ["─", ($space | fit(24))] | . as [$l, $name]
          | $l * 2 + " " + $name + " " | . + $l * ([32 - cols, 1] | max) else "" end),
        # herdr indents every row but a card's first by two columns, so a title that comes first brings its own
        card_title: ($indent + ($icon[.agent_status] // (if .tokens.flag == "●" then "●" else "○" end)) + " " + $title),
        card_cmd: ($lines[0] // ""), card_cmd2: ($lines[1] // ""), card_cmd3: ($lines[2] // ""), card_cmd4: ($lines[3] // ""),
        # the branch, unless it is the main one, which the workspace's row in Spaces shows, or the question names it
        card_where: (if $open and ($fact.branch // "" | IN("", "main", "master") | not) and ($ask | contains($fact.branch) | not)
          then "⌥ " + $fact.branch | line else "" end),
        card_model: (if .agent_status == "working" and ($fact.model // "") != "" then
            (if .agent == "claude" then "\ue1a0" else "\ue1a1" end) + "  " + $fact.model + (if ($fact.effort // "") != "" then " · " + $fact.effort else "" end) | line
          else "" end),
        card_todo: (if .agent_status == "working" and ($fact.plan // "") != "" then $fact.plan | line else "" end),
        # card.sh sends this row while the agent works; a card that folds drops it at once
        card_activity: (if $open then $a.tokens.card_activity // "" else "" end),
        card_last: ("└ " + (if .pin != "2" then $space | fit(10)
          elif $tab.label | test("^[0-9]+($|" + $blank + ")") then "tab \($tab.place)" else $tab.label | fit(10) end))
      }
    # as herdr stores it, or it would count as changed on every run
    | map_values(.[0:80] | rtrimstr(" "))
    # a working card's title is card.sh spin's: it turns the mark in front
    | if $a.agent_status == "working" then del(.card_title) else . end
    | with_entries(select(.value != ((if .key == "display_agent" then $a.display_agent else $a.tokens[.key] end) // "")))
    | (if length > 0 then ["pane", $a.pane_id, (to_entries[] | .key + "=" + .value)] else empty end),
      (if $a.agent_status == "working" then ["spin", $a.pane_id, ({id: "spin", method: "pane.report_metadata",
        params: {pane_id: $a.pane_id, source: "user:card", tokens: {card_title: ($indent + "@F@ " + $title)[0:80]}}} | tojson)] else empty end)),
  # alerts and the tab bar only know a tab by its name: a tab without a name gets its number and the title of the one
  # agent in it
  ((group_by(.tab_id) | INDEX(.[0].tab_id)) as $agents
    | $tabs[] | . as $tab
    | select(.label // "" | test("^[0-9]+($|" + $blank + ")"))
    | "\(.place)" + ($agents[.tab_id] // [] | if length == 1 then $blank + (.[0] | .terminal_title_stripped // .agent | fit(16)) else "" end)
    | select(. != $tab.label)
    | ["tab", $tab.tab_id, .]),
  ($in.snapshot.workspaces[] | . as $w
    | [$in.snapshot.agents[] | select(.workspace_id == $w.workspace_id)] | marks
    | select(. != ($w.tokens.card_count // ""))
    | ["workspace", $w.workspace_id, "card_count=" + .])
| map(gsub("[\t\r\n]"; " ")) | join("\t")
