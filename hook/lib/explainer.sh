# Explainer layer: one model line → one boxed pi run → a rendered, checked page, or SKIP.
# The log is untrusted, so pi gets `write` only (`write,edit` to repair) and never reads or runs anything.

prompt_build() {   # set sys. Static, so the provider's prefix cache hits across runs; the language line goes last.
  sys=(--no-extensions --system-prompt "$(contract)" --no-skills)
  local doc
  for doc in SKILL.md references/{style-guide,kit,motion}.md; do
    sys+=(--append-system-prompt "$(printf '<doc path="%s">\n%s\n</doc>' "$VE/$doc" "$(cat "$VE/$doc")")"); done
  sys+=(--append-system-prompt "Write the page in the language of the agent's replies in the log, even though these instructions are in English.")
}

pi_boxed() {   # pi_boxed <tools> [runner...]: stdin → one pi call in the box, on a fresh scratch dir
  local tools=$1; shift
  scratch_fresh "$tmp" || return 1
  box_run "$tmp" "$@" pi -p ${model:+--model "$model"} --tools "$tools" --no-context-files --agent-dir "$tmp/pi-agent" \
    "${sys[@]}" --session "$J"
}

render() { node "$VE/kit/render.mjs" "$src" --no-models 2>&1; }   # --no-models: render runs outside the box

explain() {   # explain <tag> <model> [runner...]
  local tag=$1 model=$2; shift 2
  local page="$id-$tag" J="$D/runs/$id-$tag.jsonl" src="$OUT/$id-$tag.src.html" tmp res out ok
  tmp=$(scratch_new) || return 1
  trap "rm -rf '$tmp'; exit 1" HUP INT TERM   # removed at the end; bash fires no EXIT trap in these jobs

  # A fresh session each run with the whole segment: the explainer never sees its own past pages, and the request
  # grows as a prefix of the next. The fixed id keeps that prefix stable.
  printf '{"type":"session","version":3,"id":"00000000-0000-7000-8000-0000000e0e0e","timestamp":"%s","cwd":"%s"}\n' \
    "$(date -u +%FT%T.000Z)" "$D" >"$J"
  # Single-quoted format: an apostrophe in it would break the hook. The varying lines stay last, for the cache.
  res=$(printf '<log>\n%s\n</log>\n\nEntry: ## %s\nPage source: %s\n' "$(sed -n "${first},${end}p" "$L")" "$id" "$src" \
    | pi_boxed write "$@" 2>&1 | tail -1)

  local want=${model##*:} got; [ "$want" = "$model" ] && want=   # pi may run another thinking level silently
  got=$(jq -r 'select(.type=="thinking_level_change") | .thinkingLevel' "$J" 2>/dev/null | tail -1)
  [ -n "$want" ] && [ -n "$got" ] && [ "$want" != "$got" ] && echo "ERROR thinking $want ran as $got: $page"
  jq -sc --arg id "$page" '[.[] | select(.type=="message" and .message.role=="assistant") | .message.usage]
    | {id: $id, steps: length, first_cacheRead: .[0].cacheRead, first_input: .[0].input,
       input: (map(.input) | add), cacheRead: (map(.cacheRead) | add), output: (map(.output) | add)}' "$J" >>"$D/usage.log"

  if [ -f "$src" ]; then
    out=$(render); ok=$?
    grep -q 'Visual check skipped' <<<"$out" && echo "ERROR visual check skipped: $page"   # no pass, but not the model's to fix
    # Render passes these with exit 0; both still need a repair.
    grep -q 'no kit marker' <<<"$out" && { ok=1; out+=$'\n✗ no kit marker: <head> needs exactly <link rel="stylesheet" href="kit.css" data-ve-kit>'; }
    grep -q 'runs under box' <<<"$out" && ok=1
    if [ "$ok" != 0 ]; then
      echo "first render (sent back for repair):"; grep -E '✗|runs under box' <<<"$out"
      printf 'The script checked the page at %s and found these problems:\n%s\nFix every problem listed above: edit those parts of the file, or write it whole. The script renders and checks it again. Then reply: done\n' \
          "$src" "$(grep -v 'Look at:' <<<"$out")" | pi_boxed write,edit "$@" >/dev/null 2>&1
      out=$(render)
    fi
    echo "$out"
    [ "$tag" = "$show_tag" ] && [ -f "$OUT/$page.html" ] && open_page "$OUT/$page.html"
  fi

  # Keep the log's line range in the run file, not a copy of the log.
  jq -c --arg r "<log> lines ${first}-$end of $L </log>" 'if .type=="message" and .message.role=="user" and (.message.content[0].text // "" | startswith("<log>"))
    then .message.content[0].text |= ($r + (split("</log>") | last)) else . end' "$J" >"$J.tmp" && mv "$J.tmp" "$J"
  echo "$(now) $page ${res:-<no reply>}"
  [ -f "$OUT/$page.html" ] && printf '→ page: %s.html | %s\n' "$page" \
    "$(grep -o '<h1[^>]*>[^<]*' "$src" | head -1 | sed 's/<h1[^>]*>//')" | append >/dev/null
  rm -rf "$tmp"
}
