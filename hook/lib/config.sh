# Config layer: what a user can set (README "Configure"). hook/setup.sh makes the pi profile.
#   XDG_STATE_HOME                parent of the data dir
#   VISUAL_EXPLAINER_OUTPUT_DIR   pages
#   <data dir>/models             one `<tag> <provider/model[:effort]> [runner...]` per line, # comments
#   <data dir>/contract.md        the explainer's instructions, in place of hook/contract.md
#   <data dir>/pi-agent/          the explainer's pi profile; its default model runs when there is no models file

D=${XDG_STATE_HOME:-$HOME/.local/state}/visual-explainer-hook
OUT=${VISUAL_EXPLAINER_OUTPUT_DIR:-$HOME/.agents/diagrams}
VE=$H/../plugins/visual-explainer
export VISUAL_EXPLAINER_WIDTHS=1280

contract() { if [ -f "$D/contract.md" ]; then cat "$D/contract.md"; else cat "$H/contract.md"; fi; }

model_lines() {   # the first line is the one whose page opens; no file = `default`, with no model
  if [ -f "$D/models" ]; then sed 's/#.*//' "$D/models"; echo; else echo default; fi | sed '/^[[:space:]]*$/d'
}

# config_check: the page dir is writable in the box, so it must not hold the data dir, ~/.pi or this repo (code that
# runs unboxed); a page dir inside one of them could not be written. Slashes normalized, so / nests with everything.
config_check() {
  mkdir -p "$D" "$OUT" "$HOME/.pi"
  local o p; o=$(readlink -f "$OUT") || return 1; o=${o%/}/
  for p in "$D" "$HOME/.pi" "$H/.."; do p=$(readlink -f "$p") || return 1; p=${p%/}/
    case "$o" in "$p"*) ;; *) case "$p" in "$o"*) ;; *) continue ;; esac ;; esac
    echo "$(now) ERROR page dir $OUT and ${p%/} nest: explainer skipped" >>"$D/run.log"; return 1
  done
}
