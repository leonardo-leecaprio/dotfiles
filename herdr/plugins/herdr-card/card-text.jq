# card-text.jq: text measured in terminal columns. A Hangul or Hanja character takes two, and so does an emoji.
def cols: [8986, 8987, 9193, 9194, 9195, 9196, 9200, 9203, 9889, 9917, 9918, 9940, 9989, 10024, 10060, 10062, 10067, 10068, 10069, 10071, 10133, 10134, 10135, 11035, 11036, 11088, 11093] as $emoji
  | explode | map(if . >= 4352 and (. <= 4447 or (. >= 11904 and . <= 55203) or (. >= 63744 and . <= 64255)
    or (. >= 65040 and . <= 65135) or (. >= 65281 and . <= 65376) or (. >= 127744 and . <= 129791) or (. as $c | $emoji | index($c) != null)) then 2 else 1 end) | add // 0;

# [as much as fits in $n columns, the rest]
def cut($n): reduce (explode[] | [.] | implode) as $c (["", ""];
    if .[1] == "" and (.[0] + $c | cols) <= $n then .[0] += $c else .[1] += $c end);

# [first row, the rest]: broken at a space, else after a "/" of a path, unless that would leave more than 20
# characters of the row unused
def wrap($n): cut($n) | if .[1] == "" or (.[1] | startswith(" ")) then .[1] |= ltrimstr(" ")
    else . as [$a, $b] | ($a | capture("^(?<row>.+) (?<word>[^ ]{1,20})$") // capture("^(?<row>.+/)(?<word>[^ /]{1,20})$")
      | [.row, .word + $b]) // . end;

# cut to $n columns, with "…" in the last one
def fit($n): if cols <= $n then . else (cut($n - 1)[0] | rtrimstr(" ")) + "…" end;

# one line of a card under its title, for sidebar_width = 36: 31 columns beside a scrollbar, 2 of them for the
# branch. The tail (a duration, a count) always stays whole.
def line($tail): "│ " + fit(29 - ($tail | cols)) + $tail;
def line: line("");

# up to $n rows of a question, beside "│ ", the rows after the first two columns in, so they read as one; what is
# left over ends the last one
def rows($n): [wrap(29) | recurse(.[1] | select(. != "") | wrap(27))] as $r
  | if ($r | length) <= $n then $r | map(.[0]) else ($r[:$n - 1] | map(.[0])) + [$r[$n - 1] | join(" ")] end
  | to_entries | map(.key as $k | .value | rtrimstr(" ") | if $k == 0 then fit(29) else "  " + fit(27) end);
