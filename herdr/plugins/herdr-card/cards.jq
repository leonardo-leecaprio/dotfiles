# cards.jq: everything on screen that depends on more than one session: each card's place, state and folding,
# the agents per state of a workspace, the names of the tabs. card.sh cards carries out what this prints.
#   in   {snapshot, facts: {<pane id>: {branch, model, effort, plan, ask, said}}}
#   out  view TAB <label>                                   the number of agents, for the head of the Agents panel, every run
#        spin TAB <pane id> TAB <request>                    per working card, every run: the request that sets its
#                                                            title, with @F@ where card.sh spin puts the turning mark
#        pane TAB <pane id> TAB <token>=<value> TAB ...   only what has to change
#        workspace TAB <workspace id> TAB card_wait=×1 TAB card_done=✓1 TAB card_work=●2   only what has to change
#        tab TAB <tab id> TAB <name>
include "card-text";

# the marks of GitHub's checks, which most people read at a glance: × waits for you (red), ✓ finished (green),
# ● at work (yellow), ○ at rest (grey). A working card turns its own mark (card.sh spin)
{blocked: "×", done: "✓"} as $icon
# the mark an agent counts under: that of its group in the Agents panel, so an agent marked unread counts as finished
# and one settled by hand as at rest
| def mark: if .agent_status == "blocked" then "×" elif .agent_status == "working" then "●"
    elif .agent_status == "done" and .tokens.flag != "⚑" or .tokens.flag == "●" then "✓" else "○" end;
def counts: (map(mark) | group_by(.) | map({(.[0]): ((.[0]) + (length | tostring))}) | add // {});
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
# the cards in each group, for its header
| (group_by(if .pin == "2" then .workspace_id elif .pin > "2" then "rest" else .pin end)
    | map({(.[0] | if .pin == "2" then .workspace_id elif .pin > "2" then "rest" else .pin end): length}) | add // {}) as $sizes
# each card's place from the top, which herdr's view sorts by (card_pos) and prefix+shift+1..9 counts
| (sort_by([.pin, (.workspace_id as $w | $order | index($w)), (.pane_id as $p | if $heads | index($p) then 0 else 1 end),
    .tokens.rank // "9", -(.state_change_seq // 0)]) | to_entries | map({(.value.pane_id): (.key + 1)}) | add // {}) as $pos
# a total above cards that do not all fit says that some are below. herdr draws the label in one colour, so the counts
# per state, which need theirs, are on the group headers
| ["view", ($in.snapshot.agents | length | if . == 0 then "by space" else "\(.) total" end)],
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
    # the key that goes to the card, and the workspace when its group is not one; past the ninth, its tab
    | (if $pos[.pane_id] <= 9 then "⇧\($pos[.pane_id])" + (if .pin != "2" then " " + ($space | fit(10)) else "" end)
        else (if .pin != "2" then $space | fit(10) elif $tab.label | test("^[0-9]+($|" + $blank + ")") then "tab \($tab.place)"
        else $tab.label | fit(10) end) end) as $where
    # a card at rest is one row, its title and where it is, unless its context is at 75%+: that needs its last row
    | ((.agent_status != "working" and .agent_status != "blocked")
        and ($a.tokens.card_ctx_hi // "") + ($a.tokens.card_ctx_crit // "") == "") as $folded
    | ((.terminal_title_stripped // .agent) | if $folded then fit(29 - 3 - ($where | cols)) else . end) as $title
    # what the agent asks, in up to four rows. The file keeps the last question of the pane, which may be long answered
    | (if .pin == "0" and .agent == "claude" then $fact.ask // "" else "" end) as $ask
    | ($ask | if . == "" then [] else rows(4) | map(line) end) as $lines
    # the question a finished agent closed its turn with: it waits for an answer, though herdr calls it done
    | (if .agent_status == "done" and .pin == "1" and .agent == "claude" then $fact.said // "" else "" end
        | if . == "" then [] else rows(2) | map(line) end) as $said
    | {
        # herdr's phone layout ignores the rows and lists this name after the tab and the state. It calls an agent
        # idle that finished while nobody was attached
        display_agent: (if $ask != "" then $ask else (if .agent_status == "done" then "✓ " else "" end) + (.terminal_title_stripped // .agent) end),
        card_pin: .pin,
        card_head: (if $head then "0" else "1" end),
        # only the group that waits has a heavy line
        card_group: (if $head then $sizes[if .pin == "2" then .workspace_id elif .pin > "2" then "rest" else .pin end] as $n
          | {"0": ["━", "needs you"], "1": ["─", "finished"], "3": ["─", "at rest"], "4": ["─", "at rest"]}[.pin] // ["─", ($space | fit(21))]
          | . as [$l, $name] | $l * 2 + " " + $name + " \($n) " | . + $l * ([32 - cols, 1] | max) else "" end),
        # herdr indents every row but a card's first by two columns, so a title that comes first brings its own
        card_title: ($indent + ($icon[.agent_status] // (if .tokens.flag == "●" then "●" else "○" end)) + " " + $title),
        card_cmd: ($lines[0] // ""), card_cmd2: ($lines[1] // ""), card_cmd3: ($lines[2] // ""), card_cmd4: ($lines[3] // ""),
        card_said: ($said[0] // ""), card_said2: ($said[1] // ""),
        # the branch, unless it is the main one, which the workspace's row in Spaces shows, or the question names it
        card_where: (if $open and ($fact.branch // "" | IN("", "main", "master") | not)
            and ($ask | split(" ") | map(sub("^[^/]*:|^origin/"; "")) | index($fact.branch) | not)
          then "⌥ " + $fact.branch | line else "" end),
        card_model: (if .agent_status == "working" and ($fact.model // "") != "" then
            (if .agent == "claude" then "\ue1a0" else "\ue1a1" end) + "  " + $fact.model + (if ($fact.effort // "") != "" then " · " + $fact.effort else "" end) | line
          else "" end),
        card_todo: (if .agent_status == "working" and ($fact.plan // "") != "" then $fact.plan | line else "" end),
        # card.sh sends this row while the agent works; a card that folds drops it at once
        card_activity: (if $open then $a.tokens.card_activity // "" else "" end),
        card_pos: ($pos[.pane_id] | if . < 10 then "0" else "" end + tostring),
        card_tag: (if $folded then $where else "" end),
        card_last: (if $folded then "" else "└ " + $where end),
        # herdr-agent-inbox's time in state, on the last row
        card_since: (if $folded then "" else $a.tokens.since // "" end),
        # card.sh sends the context; it goes with the last row
        card_ctx_n: (if $folded then "" else $a.tokens.card_ctx_n // "" end),
        card_ctx_mid: (if $folded then "" else $a.tokens.card_ctx_mid // "" end)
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
    # each in its own colour, so a token each; those at rest are left out, as they need nothing
    | [$in.snapshot.agents[] | select(.workspace_id == $w.workspace_id)] | counts as $n
    | {card_wait: ($n["×"] // ""), card_done: ($n["✓"] // ""), card_work: ($n["●"] // "")}
    | with_entries(select(.value != ($w.tokens[.key] // "")))
    | select(length > 0)
    | ["workspace", $w.workspace_id, (to_entries[] | .key + "=" + .value)])
| map(gsub("[\t\r\n]"; " ")) | join("\t")
