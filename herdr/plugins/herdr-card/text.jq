# text.jq: text measured in terminal columns. A Hangul or Hanja character takes two.
def cols: explode | map(if . >= 4352 and (. <= 4447 or (. >= 11904 and . <= 55203) or (. >= 63744 and . <= 64255)
    or (. >= 65040 and . <= 65135) or (. >= 65281 and . <= 65376) or (. >= 127744 and . <= 129791)) then 2 else 1 end) | add // 0;

# cut to $n columns, with "…" in the last one
def fit($n): if cols <= $n then . else
    reduce (explode[] | [.] | implode) as $c ({text: "", width: 0};
      if .full or .width + ($c | cols) > $n - 1 then .full = true else .text += $c | .width += ($c | cols) end)
    | .text + "…" end;

# one line of a card under its title: 30 columns, 29 beside a scrollbar, 2 of them for the branch. The tail
# (a duration, a count) always stays whole.
def line($tail): "│ " + fit(27 - ($tail | cols)) + $tail;
def line: line("");
