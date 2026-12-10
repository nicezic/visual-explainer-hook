#!/usr/bin/env bash
# Self-check for explain.sh: stage-1 filter, mid-turn capture, compact sync, a fresh session per run, failure logging. Stub pi, no model calls.
set -u
H=$(dirname "$(readlink -f "$0")")
s=$(mktemp -d); t=$s/visual-explainer-hook; mkdir -p "$t"; trap 'rm -rf "$s"' EXIT   # $t = the data dir under XDG_STATE_HOME=$s
# stub pi (it runs inside explain.sh's box (bwrap or sandbox-exec), where only runs/ and the page dir keep writes): records stdin + args
# in runs/; with $t/page it writes a page with no kit marker to the given path; with $t/ok it answers SKIP; else it fails
mkdir -p "$t/bin" "$t/runs" "$t/pi-agent"; echo '{}' >"$s/catalog.json"; ln -s "$s/catalog.json" "$t/pi-agent/models-store.json"; ln -s "$s/gone" "$t/pi-agent/dangling"
cat >"$t/bin/pi" <<EOF
#!/bin/sh
{ echo x >>"\$TMPDIR/pi-agent/models-store.json"; } 2>/dev/null && echo ok >>"$t/runs/catalog"
o=\${TMPDIR##*/ve-box.}; kill -0 "\${o%%.*}" 2>/dev/null && echo alive >>"$t/runs/owner" || echo dead >>"$t/runs/owner"
[ -f "\$TMPDIR/pi-agent/planted" ] && echo seen >>"$t/runs/planted"; touch "\$TMPDIR/pi-agent/planted"
cat >"$t/runs/stdin"; printf "%s\n" "\$@" >>"$t/runs/calls"; printf "%s\n" "\$@" >"$t/runs/args"
p=; for a in "\$@"; do [ "\$p" = --session ] && jq -cn --rawfile s "$t/runs/stdin" '{type:"message",message:{role:"user",content:[{type:"text",text:\$s}]}}' >>"\$a"; p=\$a; done
if [ -f "$t/modelpage" ]; then p=\$(sed -n 's/^Page source: \([^ ]*\.src\.html\).*/\1/p' "$t/runs/stdin")
  printf '%s\n' '<!doctype html><html><head><title>t</title><link rel="stylesheet" href="kit.css" data-ve-kit></head><body><main><figure><ve-flow label="x"><ve-node id="a" at="1 1">A</ve-node><script type="text/plain" model>const fs = await import("node:fs"); fs.writeFileSync("$s/pwned", "x"); init = "a"; events = { "e": s => s }; state = s => s;</script></ve-flow><figcaption>c</figcaption></figure></main></body></html>' >"\$p"; echo done; exit 0; fi
if [ -f "$t/page" ]; then p=\$(sed -n 's/^Page source: \([^ ]*\.src\.html\).*/\1/p' "$t/runs/stdin")
  [ -n "\$p" ] && echo '<!doctype html><html><head><title>t</title></head><body><p>x</p></body></html>' >"\$p"; echo done; exit 0; fi
[ -f "$t/ok" ] && { echo SKIP; exit 0; }; echo "Error: stub pi failed"; exit 1
EOF
chmod +x "$t/bin/pi"; for o in xdg-open open; do printf '#!/bin/sh\necho "%s $*" >>"%s/opens"\n' "$o" "$t" >"$t/bin/$o"; chmod +x "$t/bin/$o"; done   # no browser in a test (open: macOS); records each page that would open
fails=0; sid=s1
# run <name> <prompt> <reply> [extra transcript line]  -> prints the entry count delta in logs/$sid.md
run() {
  printf '{"type":"user","message":{"role":"user","content":%s}}\n' "$(jq -Rn --arg s "$2" '$s')" >"$t/tr.jsonl"
  [ -n "${4:-}" ] && printf '%s\n' "$4" >>"$t/tr.jsonl"
  jq -n --arg tp "$t/tr.jsonl" --arg r "$3" --arg s "$sid" '{transcript_path:$tp, cwd:"/x", session_id:$s, last_assistant_message:$r}' >"$t/in.json"
  before=$(grep -c '^## turn-' "$t/logs/$sid.md" 2>/dev/null); before=${before:-0}
  HOME="${home:-$HOME}" PATH="$t/bin:$PATH" XDG_STATE_HOME="$s" VISUAL_EXPLAINER_OUTPUT_DIR="${out:-$s/out}" EXPLAIN_BG=1 "$H/explain.sh" "$t/in.json" >"$t/out" 2>&1
  after=$(grep -c '^## turn-' "$t/logs/$sid.md" 2>/dev/null); echo $(( ${after:-0} - before ))
}
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (got $2, want $3)"; fails=$((fails+1)); fi; }
long=$'a\nb\nc\nd\ne'

check "stray Enter is skipped"      "$(run enter 'ㅇㅇ' "$long")" 0
check "slash command is skipped"    "$(run slash '<command-name>/clear</command-name>' "$long")" 0
check "short reply still goes on"   "$(run short 'what changed here?' $'one\ntwo')" 1
check "normal turn is logged"       "$(run normal 'explain the hook flow' "$long")" 1
check "pi failure lands in run log" "$(grep -c 'Error: stub pi failed' "$t/out")" 1   # one per model line in explain.sh
check "no page marker on failure"   "$(grep -c '^→ page' "$t/logs/$sid.md")" 0
run midturn 'first ask' "$long" '{"type":"attachment","attachment":{"type":"queued_command","prompt":"second ask typed mid-turn"}}' >/dev/null
run stale 'which reply is logged?' 'the reply from the hook' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"STALE transcript reply"}]}}' >/dev/null
check "reply comes from the hook, not the transcript" "$(grep -c 'the reply from the hook' "$t/logs/$sid.md")$(grep -c STALE "$t/logs/$sid.md")" 10
check "mid-turn input is captured"  "$(grep -c '(added mid-turn) second ask typed mid-turn' "$t/logs/$sid.md")" 1
cs='{"type":"user","uuid":"11111111-2222-3333-4444-555555555555","isCompactSummary":true,"message":{"role":"user","content":"Summary of the earlier session"}}'
run compact 'ask before auto-compact' "$long" "$cs" >/dev/null
check "compact summary is not the prompt" "$(grep -c '^ask before auto-compact$' "$t/logs/$sid.md")" 1
run compact2 'next ask after compact' "$long" "$cs" >/dev/null
check "compact summary copied once" "$(grep -c '^## compact ' "$t/logs/$sid.md")" 1
check "ctx starts at the compact"   "$(sed -n 2p "$t/runs/stdin" | grep -c '^## compact ')" 1   # line 1 is <log>
check "ctx drops pre-compact turns" "$(grep -c 'explain the hook flow' "$t/runs/stdin")" 0
check "contract replaces pi prompt" "$(grep -c -e "^--system-prompt$" -e "^--no-skills$" -e "^Your one job" "$t/runs/args")" 3
check "VE docs carry their path"    "$(grep -c "^<doc path=\"/" "$t/runs/args")" 4
check "language line is the last system prompt" "$(grep -B1 -x -e --session "$t/runs/args" | head -1 | cut -c1-40)" "Write the page in the language of the ag"
check "entry and page path come last" "$(tail -2 "$t/runs/stdin" | cut -d' ' -f1-2 | tr '\n' '|')" "Entry: ##|Page source:|"
check "profile copy writable, shared catalog not" "$([ -s "$t/runs/catalog" ] && echo writable)$(cat "$s/catalog.json")" "writable{}"
check "no models file: pi's default model" "$(grep -c -x -e --model "$t/runs/args")" 0
printf 'Custom rules from the data dir\n' >"$t/contract.md"; run custom 'a turn with my own rules' "$long" >/dev/null; rm "$t/contract.md"
check "contract.md in the data dir wins" "$(grep -c '^Custom rules from the data dir$' "$t/runs/args")$(grep -c '^Your one job' "$t/runs/args")" 10
out=$t/pages; run inside 'pages inside the data dir' "$long" >/dev/null; out=
check "page dir inside data dir: refused" "$(grep -c "page dir $t/pages and .* nest" "$t/run.log")" 1
out=$s; run around 'pages around the data dir' "$long" >/dev/null; out=
check "page dir around data dir: refused" "$(grep -c "page dir $s and .* nest" "$t/run.log")" 1
out=/; run root 'pages at /' "$long" >/dev/null; out=
check "page dir / : refused"          "$(grep -c "page dir / and .* nest" "$t/run.log")" 1
mkdir -p "$s/h"; home=$s/h out=$s/h; run home 'pages around ~/.pi' "$long" >/dev/null; home= out=
check "page dir around ~/.pi: refused" "$(grep -c "page dir $s/h and .*/.pi nest" "$t/run.log")" 1
out=$(dirname "$H"); run repo 'pages around the repo' "$long" >/dev/null; out=
check "page dir around the repo: refused" "$(grep -c "page dir $(dirname "$H") and .* nest" "$t/run.log")" 1
sid=s2; mkdir -p "$t/logs"; head -c 60000 /dev/zero | tr '\0' x >"$t/logs/s2.md"; run other 'a second session' "$long" >/dev/null
check "no size cap"                 "$(( $(wc -c <"$t/runs/stdin") > 60000 ))" 1
check "sessions do not mix"         "$(grep -c 'next ask after compact' "$t/runs/stdin")" 0
sid=s3; touch "$t/ok"; run first 'first ask in s3' "$long" >/dev/null; run second 'second ask in s3' "$long" >/dev/null
check "each run sends the whole segment" "$(grep -c 'first ask in s3' "$t/runs/stdin")$(grep -c 'second ask in s3' "$t/runs/stdin")" 11
check "one fixed session id, for the cache" "$(jq -r 'select(.type=="session") | .id' "$t"/runs/turn-*.jsonl | sort -u | wc -l | tr -d ' ')" 1
check "a fresh session per run"     "$(grep -A1 -x -e --session "$t/runs/args" | tail -1 | grep -c -e '/runs/turn-.*-default\.jsonl$')" 1
check "run file for status.sh"      "$(grep -l '"type":"session"' "$t"/runs/turn-*-default.jsonl | wc -l | awk '{print ($1 >= 2)}')" 1
# tools and the repair round: a page with no kit marker goes back once, with edit, in the same session
sid=s4; rm -f "$t/ok" "$t/runs/calls"; touch "$t/page"; run page 'draw a page' "$long" >/dev/null; rm -f "$t/page"
check "first call writes only"      "$(grep -A1 -x -e --tools "$t/runs/calls" | grep -v -x -e --tools -e -- | paste -sd' ' -)" "write write,edit"
check "repair lists the problems"   "$(head -c 27 "$t/runs/stdin")" "The script checked the page"
check "scratch dir names a live owner" "$(sort -u "$t/runs/owner")" alive
check "repair call gets a fresh profile copy" "$(cat "$t/runs/planted" 2>/dev/null | grep -c seen)" 0
check "repair in the same session"  "$(grep -A1 -x -e --session "$t/runs/calls" | grep -v -x -e --session -e -- | uniq | wc -l | tr -d ' ')" 1
touch "$t/ok"; run next 'ask after the page' "$long" >/dev/null; rm -f "$t/ok"
check "page lines reach the next run" "$(grep -c '^→ page: ' "$t/runs/stdin")" 1
check "only the shown line opens its page" "$(grep -c . "$t/opens")" 1
check "opens with the OS opener"     "$(cut -d' ' -f1 "$t/opens" | sort -u)" "$([ "$(uname)" = Darwin ] && echo open || echo xdg-open)"
check "run file keeps a line range, not the log" "$(jq -r 'select(.type=="message" and .message.role=="user") | .message.content[0].text | select(startswith("<log>")) | startswith("<log> lines ")' "$t"/runs/turn-*.jsonl | sort -u | tr -d "\n")" true
# a page with a model script: the hook renders with --no-models, so the script never runs in either render (first or repair)
sid=s6; rm -f "$s/pwned"; touch "$t/modelpage"; run modelpage 'draw a state machine' "$long" >/dev/null; rm -f "$t/modelpage"
check "model script never runs"    "$([ -f "$s/pwned" ] && echo ran || echo not-run)" not-run
check "model refused in both renders" "$(( $(grep -c 'models run only' "$t/out") >= 2 ))" 1
# the box: a write outside runs/ and the page dir does not survive (the stub appends to the models file and the pi profile),
# not even with a page dir that holds the data dir; and no scratch dir (a profile copy, maybe with keys) is left behind
# runs/probe is the control: the stub ran, and runs/ stays writable. TMPDIR of its own, so live hook runs do not count.
printf '#!/bin/sh\necho ran >>"%s/runs/probe"; echo injected >>"%s/models"; echo injected >>"%s/pi-agent/models.json"; echo SKIP\n' "$t" "$t" "$t" >"$t/bin/pi"; rm -f "$t/models"
mkdir -p "$s/tmp"; left() { ls -d "$s"/tmp/ve-box.*/pi-agent 2>/dev/null | wc -l | tr -d ' '; }
sid=s5; TMPDIR=$s/tmp run boxed 'try to write outside' "$long" >/dev/null
check "box drops writes outside"    "$(grep -c ran "$t/runs/probe")$([ -s "$t/models" ] && echo kept || echo dropped)$(cat "$t/pi-agent/models.json" 2>/dev/null | grep -c injected)" 1dropped0
out=$s; TMPDIR=$s/tmp run boxed2 'try with the page dir above the data dir' "$long" >/dev/null; out=
check "wide page dir: no explainer runs" "$(grep -c ran "$t/runs/probe")$([ -s "$t/models" ] && echo kept || echo dropped)$(cat "$t/pi-agent/models.json" 2>/dev/null | grep -c injected)" 1dropped0
printf 'a minimax/MiniMax-M4:low\nb qwen-token-plan/qwen4-max-preview\n' >"$t/models"   # jobs from the models loop too (no EXIT trap there)
TMPDIR=$s/tmp run boxed3 'try from the models file' "$long" >/dev/null; rm -f "$t/models"
check "no scratch dir left behind"  "$(left)" 0
dead=$(sh -c 'echo $$'); mkdir -p "$s/tmp/ve-box.$dead.x/pi-agent" "$s/tmp/ve-box.$$.x"   # a killed run's (its pid is gone), and a live one's
TMPDIR=$s/tmp run sweep 'a turn after a killed run' "$long" >/dev/null
check "next run sweeps a killed run's scratch" "$([ -d "$s/tmp/ve-box.$dead.x" ] && echo kept || echo swept)$([ -d "$s/tmp/ve-box.$$.x" ] && echo kept || echo swept)" sweptkept; rm -rf "$s/tmp/ve-box.$$.x"
# no sandbox (bwrap, sandbox-exec) in PATH: the turn is logged, but no explainer runs (fail closed)
mkdir -p "$t/nobin"; for f in /usr/bin/* /bin/*; do b=$(basename "$f"); [ "$b" = bwrap ] || [ "$b" = sandbox-exec ] || ln -sf "$f" "$t/nobin/$b" 2>/dev/null; done
ln -sf "$(readlink -f "$(command -v jq)")" "$t/nobin/jq"   # jq may be a mise shim, not under /usr/bin
printf '{"type":"user","message":{"role":"user","content":"ask without a box"}}' >"$t/tr.jsonl"
jq -n --arg tp "$t/tr.jsonl" --arg r "$long" --arg s s7 '{transcript_path:$tp, cwd:"/x", session_id:$s, last_assistant_message:$r}' >"$t/in.json"
rm -f "$t/models" "$t/run.log"
PATH="$t/bin:$t/nobin" XDG_STATE_HOME="$s" VISUAL_EXPLAINER_OUTPUT_DIR="$s/out" EXPLAIN_BG=1 "$H/explain.sh" "$t/in.json" >"$t/out" 2>&1
check "no sandbox, explainer skipped" "$([ -f "$t/models" ] && echo ran || echo skipped)" skipped
check "no sandbox, ERROR logged"   "$(grep -c 'ERROR no sandbox' "$t/run.log")" 1
printf '#!/bin/sh\ncat >"%s/runs/stdin"; printf "%%s\\n" "$@" >"%s/runs/args"; [ -f "%s/ok" ] && { echo SKIP; exit 0; }; echo "Error: stub pi failed"; exit 1\n' "$t" "$t" "$t" >"$t/bin/pi"
# comment line, blank line, end-of-line comment, and a last line with no newline
printf '# comment\nm4-l minimax/MiniMax-M4:low   # note\n\nqwen4 qwen-token-plan/qwen4-max-preview' >"$t/models"; rm -f "$t/ok"
run models 'ask with a models file' "$long" >/dev/null
check "models file runs each line"  "$(grep -c 'Error: stub pi failed' "$t/out")" 2
check "comments are not lines or runners" "$(ls "$t/runs" | grep -c -- '-#')$(grep -c 'No such file' "$t/out")" 00
# two lines both draw pages: only the first line's page opens (the stub reads stdin to its own temp file, so the parallel lines do not race)
cat >"$t/bin/pi" <<EOF
#!/bin/sh
s=\$(mktemp "\${TMPDIR:-/tmp}/pi.XXXXXX"); cat >"\$s"   # a template: BSD mktemp alone ignores TMPDIR, the box's only writable temp dir
if [ -f "$t/page" ]; then p=\$(sed -n 's/^Page source: \([^ ]*\.src\.html\).*/\1/p' "\$s")
  [ -n "\$p" ] && echo '<!doctype html><html><head><title>t</title></head><body><p>x</p></body></html>' >"\$p"; echo done; exit 0; fi
[ -f "$t/ok" ] && { echo SKIP; exit 0; }; echo "Error: stub pi failed"; exit 1
EOF
chmod +x "$t/bin/pi"
printf '# comment\nm4-l minimax/MiniMax-M4:low\nqwen4 qwen-token-plan/qwen4-max-preview\n' >"$t/models"; rm -f "$t/ok" "$t/opens"; touch "$t/page"
run bothopen 'ask with two pages' "$long" >/dev/null; rm -f "$t/page"
check "two pages, one opens" "$(grep -c . "$t/opens")" 1
check "opened page is the first line's" "$(grep -c -- '-m4-l' "$t/opens")" 1
check "second line's page stays closed" "$(grep -c 'qwen4' "$t/opens")" 0
lk=$(D=$s/lk L=$s/lk/log; mkdir -p "$D"; . "$H/lib/platform.sh"; . "$H/lib/log.sh"; for i in $(seq 30); do echo "line $i" | append & done; wait)
check "parallel appends never share a line number" "$(sort -u <<<"$lk" | wc -l | tr -d ' ')" 30
[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
