#!/usr/bin/env bash
# Claude Code Stop hook: log this turn, then let each explainer model draw a visual-explainer page for it, or SKIP.
# Setup: hook/setup.sh. Layers in hook/lib/: platform · config · log · explainer.
#
# Invariants (hook/test.sh checks each):
#   - The log is append-only; explainer output enters it only as one `→ page:` line.
#   - An explainer's writes last only in the page dir and runs/. With no box, no explainer runs.
#   - An explainer's tools are write (write,edit to repair): it cannot read or run anything.
#   - Only the first model line's page opens.
set -uo pipefail
H=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
for layer in platform config log explainer; do . "$H/lib/$layer.sh"; done

if [ -z "${EXPLAIN_BG:-}" ]; then   # foreground: save the hook JSON and detach, so Claude never waits
  mkdir -p "$D"; f=$(mktemp "$D/in.XXXXXX"); cat >"$f"
  EXPLAIN_BG=1 detach "$0" "$f" >>"$D/run.log" 2>&1 </dev/null
  exit 0
fi

in=$1; trap 'rm -f "$in"' EXIT
turn_read "$in"
turn_worth || exit 0
log_turn
config_check && box_init || exit 0
prompt_build
cd "$D" || exit 1   # pi puts cwd in the system prompt: keep it fixed
show_tag=$(model_lines | awk '{print $1; exit}')
while read -r tag model runner; do explain "$tag" "$model" $runner </dev/null & done < <(model_lines)
wait
exit 0
