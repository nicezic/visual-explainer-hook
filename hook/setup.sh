#!/usr/bin/env bash
# First-time setup on Linux or macOS: check what the hook needs, make the explainer's pi profile, and print the Claude
# Code settings to add. Safe to run again: it never overwrites a file, and it never edits ~/.claude/settings.json.
set -uo pipefail
H=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
. "$H/lib/platform.sh"; . "$H/lib/config.sh"
bad=0
ok()   { printf '  ok    %s\n' "$*"; }
miss() { printf '  MISS  %s\n' "$*"; bad=1; }
has()  { command -v "$1" >/dev/null; }

echo "1. Tools"
for t in jq node pi; do if has "$t"; then ok "$t"; else miss "$t (install it, then run this again)"; fi; done
has ps && ok "ps (finds killed runs' scratch dirs)" || miss "ps (procps): without it a killed run's scratch dir is never removed"
if has bwrap; then ok "box: bwrap"; elif has sandbox-exec; then ok "box: sandbox-exec"
else miss "box: install bwrap (bubblewrap); without a box no explainer runs"; fi
if [ "$(uname)" = Darwin ]; then has perl && ok "perl (stands in for setsid and flock)" || miss "perl"
else for t in setsid flock; do has "$t" && ok "$t" || miss "$t (util-linux)"; done; fi
if [ -d "$H/../node_modules/playwright-core" ]; then ok "playwright-core (render's visual check)"
else miss "playwright-core: in $H/.. run: pnpm install -D --config.auto-install-peers=false --config.lockfile=false && pnpm exec playwright-core install chromium-headless-shell"; fi

echo "2. The explainer's pi profile: $D/pi-agent"
P=$D/pi-agent S=$HOME/.pi/agent
mkdir -p "$P"
if [ -f "$P/models.json" ]; then ok "models.json (kept)"
elif [ -f "$S/models.json" ]; then cp "$S/models.json" "$P/" && ok "models.json copied from $S"
else ok "no models.json: pi's built-in providers only"; fi
if [ -e "$P/models-store.json" ]; then ok "models-store.json (kept)"
elif [ -f "$S/models-store.json" ]; then ln -s "$S/models-store.json" "$P/" && ok "models-store.json linked to $S (new models appear)"; fi
if [ -f "$P/auth.json" ]; then ok "auth.json (kept)"
elif [ -f "$S/auth.json" ]; then
  # API keys only: an OAuth login shares one refresh token with yours, and the box drops the refreshed token (HISTORY mistake 14).
  if ( umask 077; jq 'with_entries(select(.value.type == "api_key"))' "$S/auth.json" >"$P/auth.json.new" ) 2>/dev/null; then
    mv "$P/auth.json.new" "$P/auth.json"; ok "auth.json: $(jq 'length' "$P/auth.json") API key(s) copied from $S"
    skipped=$(jq -r '[to_entries[] | select(.value.type != "api_key") | .key] | join(", ")' "$S/auth.json")
    [ -n "$skipped" ] && echo "        not copied (OAuth logins break when shared): $skipped. Give those an API key in $P/models.json."
  else rm -f "$P/auth.json.new"; miss "auth.json: $S/auth.json is not valid JSON"; fi
fi
if [ -f "$P/settings.json" ]; then ok "settings.json (kept)"
else
  jq -n --slurpfile u <(cat "$S/settings.json" 2>/dev/null || echo '{}') \
    '{hideThinkingBlock: true} + ($u[0] | {defaultProvider, defaultModel} | with_entries(select(.value)))' >"$P/settings.json"
  ok "settings.json, default model: $(jq -r '[.defaultProvider, .defaultModel] | map(. // "?") | join("/")' "$P/settings.json")"
fi

# The default model runs when there is no models file: its provider needs a key in this profile.
dp=$(jq -r '.defaultProvider // empty' "$P/settings.json" 2>/dev/null)
if [ ! -f "$D/models" ] && [ -n "$dp" ]; then
  if jq -e --arg p "$dp" 'has($p)' "$P/auth.json" >/dev/null 2>&1 || jq -e --arg p "$dp" '.providers[$p].apiKey' "$P/models.json" >/dev/null 2>&1
  then ok "default provider $dp has a key"; else miss "default provider $dp has no API key in $P (an OAuth login is not copied): add one, or write a models file"; fi
fi

echo "3. Explainer models: $D/models"
if [ -f "$D/models" ]; then ok "$(model_lines | wc -l | tr -d ' ') line(s)"
else ok "none: one explainer on the profile's default model. To compare models, write one '<tag> <provider/model[:effort]>' per line."; fi
[ -f "$D/contract.md" ] && ok "your instructions: $D/contract.md" || ok "instructions: $H/contract.md (copy it to $D/contract.md to change them)"
config_check 2>/dev/null && ok "pages: $OUT" || miss "pages: $OUT nests with the data dir, ~/.pi or this repo ($(tail -1 "$D/run.log")); set VISUAL_EXPLAINER_OUTPUT_DIR elsewhere"

echo "4. Claude Code: add this to ~/.claude/settings.json (merge it into an existing \"hooks\" block):"
jq -n --arg c "$H/explain.sh" '{hooks: {Stop: [{hooks: [{type: "command", command: $c}]}]}}'
echo "   Test it: finish one Claude Code turn, then run $H/status.sh 1"
[ "$bad" = 0 ] && echo "Ready." || { echo "Fix the MISS lines, then run this again."; exit 1; }
