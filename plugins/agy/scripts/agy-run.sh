#!/usr/bin/env bash
# agy-run.sh — Claude Code wrapper around Google Antigravity CLI (`agy`).
# Subcommands: check | ask | review | image | config | help.
# `--model` (on ask) resolves an alias against `agy models` and passes the
# result to agy's own --model flag for that call only.
# `config` stores plugin-wide defaults (model, mode, effort, sandbox,
# print-timeout) that every call uses unless it passes its own flag. They
# live in the plugin's own file; agy's settings.json is never written.

set -euo pipefail

AGY_SETTINGS_FILE="${HOME}/.gemini/antigravity-cli/settings.json"
AGY_SETTINGS_LOCKDIR="${HOME}/.gemini/antigravity-cli/.agy-plugin.lock"
AGY_SETTINGS_BACKUP="${HOME}/.gemini/antigravity-cli/settings.json.agy-plugin.bak"
AGY_SETTINGS_SENTINEL="${HOME}/.gemini/antigravity-cli/.agy-plugin.patched"
AGY_PLUGIN_CONFIG_FILE="${AGY_PLUGIN_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/agy-plugin-cc/config}"

find_agy() {
  if command -v agy >/dev/null 2>&1; then
    command -v agy
    return 0
  fi
  for candidate in \
      "$HOME/.local/bin/agy" \
      "/opt/antigravity/bin/agy" \
      "/usr/local/bin/agy"; do
    if [ -x "$candidate" ]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

auth_status() {
  if [ -n "${ANTIGRAVITY_API_KEY:-}" ]; then
    echo "api-key"
  elif [ -d "$HOME/.config/antigravity" ] || [ -d "$HOME/.gemini/antigravity-cli" ]; then
    echo "oauth"
  else
    echo "missing"
  fi
}

j_esc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

cmd_check() {
  if ! path="$(find_agy | head -n1)"; then
    cat <<JSON
{ "installed": false, "path": "", "version": "", "auth": "unknown",
  "error": "agy binary not found; install with: curl -fsSL https://antigravity.google/cli/install.sh | bash" }
JSON
    return 0
  fi
  version="$("$path" --version </dev/null 2>/dev/null | head -n1 || echo unknown)"
  auth="$(auth_status)"
  printf '{ "installed": true, "path": "%s", "version": "%s", "auth": "%s", "error": "" }\n' \
    "$(j_esc "$path")" "$(j_esc "$version")" "$(j_esc "$auth")"
}

require_ready() {
  if ! path="$(find_agy)"; then
    echo "error: agy is not installed." >&2
    echo "       install: curl -fsSL https://antigravity.google/cli/install.sh | bash" >&2
    exit 127
  fi
  if [ "$(auth_status)" = "missing" ]; then
    echo "error: agy is not authenticated." >&2
    echo "       run \`agy\` once interactively, or export ANTIGRAVITY_API_KEY" >&2
    exit 1
  fi
  echo "$path"
}

# Each row, fields split by `;`: comma-separated aliases; ERE matched against the lowercased
# display name from `agy models`; ERE that wins a version tie (may be
# empty); description shown when no listing is available. Aliases pick the
# newest version in their family.
MODEL_ALIASES='flash-low;^gemini [0-9.]+ flash [(]low[)]$;;newest Gemini Flash (Low)
flash-medium,flash-med;^gemini [0-9.]+ flash [(]medium[)]$;;newest Gemini Flash (Medium)
flash,flash-high;^gemini [0-9.]+ flash [(]high[)]$;;newest Gemini Flash (High)
pro-low;^gemini [0-9.]+ pro [(]low[)]$;;newest Gemini Pro (Low)
pro,pro-high;^gemini [0-9.]+ pro [(]high[)]$;;newest Gemini Pro (High)
sonnet,claude-sonnet;^claude sonnet [0-9.]+( [(].*[)])?$;[(](thinking|high)[)]$;newest Claude Sonnet
opus,claude-opus;^claude opus [0-9.]+( [(].*[)])?$;[(](thinking|high)[)]$;newest Claude Opus
gpt-oss,gpt-oss-120b;^gpt-oss 120b( [(].*[)])?$;[(]medium[)]$;GPT-OSS 120B'

# Older agy builds lack --model, ignore it in -p runs, or hang in
# `agy models` on an open stdin.
MIN_AGY_VERSION="1.2.0"

TAB="$(printf '\t')"

AWK_VERSION_NEWER='
function newer(a, b,    x, y, na, nb, n, i) {
  na = split(a, x, "."); nb = split(b, y, ".")
  n = na > nb ? na : nb
  for (i = 1; i <= n; i++) {
    if (x[i] + 0 > y[i] + 0) return 1
    if (x[i] + 0 < y[i] + 0) return 0
  }
  return 0
}'

require_model_support() {
  local path="$1" raw version
  raw="$("$path" --version </dev/null 2>/dev/null || true)"
  version="$(printf '%s\n' "$raw" | grep -oE '[0-9]+[.][0-9]+([.][0-9]+)?' | head -n1 || true)"
  if [ -z "$version" ]; then
    echo "[wrapper] note: could not read the agy version; assuming --model works" >&2
    return 0
  fi
  if [ "$(awk -v a="$MIN_AGY_VERSION" -v b="$version" "$AWK_VERSION_NEWER"'
      BEGIN { print newer(a, b) }')" = 1 ]; then
    echo "error: agy $version is too old for --model (needs $MIN_AGY_VERSION or newer)." >&2
    echo "       update it with \`agy update\`." >&2
    exit 1
  fi
}

# Prints "id<TAB>display name" per model. Some agy builds print names only,
# in which case the id column is empty.
list_models() {
  local path="$1" raw
  raw="$("$path" models </dev/null 2>/dev/null)" || return 1
  printf '%s\n' "$raw" | awk '
    { sub(/\r$/, "") }
    /^[[:space:]]*$/ || /:[[:space:]]*$/ || /^Fetching / { next }
    {
      tab = index($0, "\t")
      if (tab > 0) { id = substr($0, 1, tab - 1); name = substr($0, tab + 1) }
      else { id = ""; name = $0 }
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", id)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
      if (name != "") print id "\t" name
    }'
}

# Line of $1 (list_models output) whose name matches ERE $2 and has the
# newest version. On a version tie, a name matching ERE $3 wins.
_newest_match() {
  printf '%s\n' "$1" | PATTERN="$2" PREFER="${3:-}" awk -F '\t' "$AWK_VERSION_NEWER"'
    NF >= 2 && tolower($2) ~ ENVIRON["PATTERN"] {
      version = ""
      count = split(tolower($2), word, " ")
      for (i = 1; i <= count; i++) if (word[i] ~ /^[0-9]+([.][0-9]+)*$/) { version = word[i]; break }
      preferred = ENVIRON["PREFER"] != "" && tolower($2) ~ ENVIRON["PREFER"]
      if (best == "" || newer(version, best_version) ||
          (!newer(best_version, version) && preferred && !best_preferred)) {
        best = $0; best_version = version; best_preferred = preferred
      }
    }
    END { if (best != "") print best }'
}

# Line of $1 whose id or name equals $2, ignoring case.
_exact_match() {
  printf '%s\n' "$1" | WANT="$2" awk -F '\t' '
    NF >= 2 && (tolower($1) == tolower(ENVIRON["WANT"]) || tolower($2) == tolower(ENVIRON["WANT"])) { print; exit }'
}

_model_name() {
  printf '%s' "${1#*"$TAB"}"
}

# The id when the listing has one, otherwise the display name.
_model_arg() {
  local id="${1%%"$TAB"*}"
  if [ -n "$id" ]; then
    printf '%s' "$id"
  else
    _model_name "$1"
  fi
}

# Prints "pattern;prefer;description" for alias $1 (already lowercased).
_alias_row() {
  local want="$1" aliases pattern prefer description
  case "$want" in ""|*,*) return 1 ;; esac
  while IFS=';' read -r aliases pattern prefer description; do
    case ",$aliases," in
      *",$want,"*) printf '%s;%s;%s' "$pattern" "$prefer" "$description"; return 0 ;;
    esac
  done <<<"$MODEL_ALIASES"
  return 1
}

# Tiers a family alias may name: `<family>-<tier>`.
FAMILY_TIERS="low medium high xhigh thinking"

_in_list() {
  case " $2 " in *" $1 "*) return 0 ;; esac
  return 1
}

# Prints "pattern;prefer;description" for a family alias $1 (lowercased):
# `<family>` or `<family>-<tier>`, where family is the word after
# "Gemini"/"Claude" in `agy models` (neon, carbon, opus, flash...). A bare
# family prefers the High tier, like `flash`. Covers names with or without
# a version number, e.g. "Gemini Neon (High)" or "Claude Opus 5.5 (Low)".
_family_row() {
  local want="$1" family tier=""
  printf '%s' "$want" | grep -Eq '^[a-z][a-z0-9]*(-[a-z]+)?$' || return 1
  family="${want%%-*}"
  if [ "$family" != "$want" ]; then
    tier="${want#*-}"
    [ "$tier" = med ] && tier=medium
    _in_list "$tier" "$FAMILY_TIERS" || return 1
  fi
  case "$family" in gemini|claude) return 1 ;; esac
  local base="^(gemini|claude) ([0-9.]+ )?${family}( [0-9.]+)?"
  if [ -n "$tier" ]; then
    printf '%s;%s;%s' "${base} [(]${tier}[)]$" "" "newest model of family '$family', tier $tier"
  else
    printf '%s;%s;%s' "${base}( [(][^)]*[)])?$" "[(](high|thinking)[)]$" "newest model of family '$family'"
  fi
}

# Table alias first, then family alias.
_any_alias_row() {
  _alias_row "$1" || _family_row "$1"
}

# Prints "family<TAB>tier, tier..." for each Gemini/Claude family in the
# list_models output $1, in listing order.
_model_families() {
  printf '%s\n' "$1" | awk -F '\t' '
    NF >= 2 {
      name = tolower($2)
      if (name !~ /^(gemini|claude) /) next
      n = split(name, w, " ")
      fam = ""; tier = ""
      for (i = 2; i <= n; i++) {
        if (w[i] ~ /^[0-9.]+$/) continue
        if (w[i] ~ /^[(]/) { tier = w[i]; gsub(/[()]/, "", tier); break }
        if (fam == "" && w[i] ~ /^[a-z][a-z0-9]*$/) fam = w[i]
      }
      if (fam == "") next
      if (!(fam in seen)) { seen[fam] = 1; order[++count] = fam; tiers[fam] = "" }
      if (tier != "" && index(", " tiers[fam] ", ", ", " tier ", ") == 0)
        tiers[fam] = tiers[fam] (tiers[fam] == "" ? "" : ", ") tier
    }
    END { for (i = 1; i <= count; i++) print order[i] "\t" tiers[order[i]] }'
}

# $1 = output fd, $2 = list_models output (may be empty).
print_model_table() {
  local fd="${1:-2}" models="${2:-}"
  {
    if [ -n "$models" ]; then
      echo "Aliases (case-insensitive), resolved against \`agy models\`:"
    else
      echo "Aliases (case-insensitive). \`agy models\` could not be read, so they are shown unresolved:"
    fi
    local aliases pattern prefer description match target
    while IFS=';' read -r aliases pattern prefer description; do
      target="$description"
      if [ -n "$models" ]; then
        match="$(_newest_match "$models" "$pattern" "$prefer")"
        if [ -n "$match" ]; then
          target="$(_model_name "$match")"
        else
          target="(not available: $description)"
        fi
      fi
      printf '  %-28s  -> %s\n' "$(printf '%s' "$aliases" | sed 's/,/, /g')" "$target"
    done <<<"$MODEL_ALIASES"
    if [ -n "$models" ]; then
      local families fam tiers row
      families="$(_model_families "$models")"
      if [ -n "$families" ]; then
        echo
        echo "Family aliases: <family> (prefers High) or <family>-<tier>:"
        while IFS="$TAB" read -r fam tiers; do
          [ -n "$fam" ] || continue
          target=""
          if row="$(_family_row "$fam")"; then
            IFS=';' read -r pattern prefer description <<<"$row"
            match="$(_newest_match "$models" "$pattern" "$prefer")"
            [ -z "$match" ] || target="$(_model_name "$match")"
          fi
          printf '  %-44s  -> %s\n' "$fam${tiers:+ (tiers: $tiers)}" "${target:-?}"
        done <<<"$families"
      fi
      echo
      echo "Available models (names and ids are accepted verbatim, case-insensitive):"
      printf '%s\n' "$models" | awk -F '\t' '{ if ($1 != "") printf "  %-32s  %s\n", $2, $1; else printf "  %s\n", $2 }'
    fi
  } >&"$fd"
}

_current_default_model() {
  [ -f "$AGY_SETTINGS_FILE" ] || return 1
  grep -oE '"model"[[:space:]]*:[[:space:]]*"[^"]*"' "$AGY_SETTINGS_FILE" 2>/dev/null \
    | sed -E 's/.*"model"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/' \
    | head -n1
}

model_value_error() {
  echo "error: --model requires a non-empty value (e.g. --model pro)" >&2
  local path models=""
  if path="$(find_agy)"; then
    models="$(list_models "$path" || true)"
  fi
  print_model_table 2 "$models"
  local current; current="$(_current_default_model 2>/dev/null || true)"
  if [ -n "$current" ]; then
    echo >&2
    echo "Tip: omit --model to use your current default (\"$current\")." >&2
  fi
  exit 64
}

# Prints the value for `agy --model`: the id when `agy models` lists one,
# otherwise the display name.
resolve_model() {
  local line
  line="$(resolve_model_line "$@")" || exit $?
  _model_arg "$line"
}

# Like resolve_model, but prints the whole "id<TAB>name" line (with an empty
# id when the listing could not be read and $2 is passed unchecked).
resolve_model_line() {
  local path="$1" input="$2"
  local lc; lc="$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')"
  local row=""; row="$(_any_alias_row "$lc" || true)"
  local models
  if ! models="$(list_models "$path")" || [ -z "$models" ]; then
    if [ -n "$row" ]; then
      echo "error: could not list models with \`agy models\` (run it directly to see why)." >&2
      echo "       aliases need that list; pass the full model name instead." >&2
      exit 1
    fi
    echo "[wrapper] note: could not list models; passing '$input' to agy unchecked" >&2
    printf '%s%s' "$TAB" "$input"
    return 0
  fi
  local match pattern prefer description
  match="$(_exact_match "$models" "$input")"
  if [ -z "$match" ] && [ -n "$row" ]; then
    IFS=';' read -r pattern prefer description <<<"$row"
    match="$(_newest_match "$models" "$pattern" "$prefer")"
    [ -n "$match" ] || echo "error: alias '$input' has no matching model in \`agy models\` (expected: $description)" >&2
  elif [ -z "$match" ]; then
    echo "error: unknown model '$input' (not an alias and not listed by \`agy models\`)" >&2
  fi
  if [ -n "$match" ]; then
    printf '%s' "$match"
    return 0
  fi
  print_model_table 2 "$models"
  exit 64
}

# Effort tiers agy puts in model names, e.g. "Gemini Neon (Medium)" with id
# gemini-4-neon-medium. agy rejects --effort with a tiered model unless the
# two agree, so an effort picks the model's sibling at that tier instead.
EFFORT_TIER_RE='none|minimal|low|medium|high|xhigh|max'

# Prints the tier of model line $1, lowercased; prints nothing if untiered.
_model_tier() {
  _model_name "$1" | tr '[:upper:]' '[:lower:]' \
    | sed -nE "s/.* [(]($EFFORT_TIER_RE)[)]$/\1/p"
}

# Prints the tiers offered for the model of line $1 in listing $2.
_model_tiers() {
  local base
  base="$(_model_name "$1" | tr '[:upper:]' '[:lower:]' | sed -E "s/ [(]($EFFORT_TIER_RE)[)]$//")"
  printf '%s\n' "$2" | BASE="$base" RE="$EFFORT_TIER_RE" awk -F '\t' '
    NF >= 2 {
      name = tolower($2)
      if (index(name, ENVIRON["BASE"] " (") != 1) next
      tier = substr(name, length(ENVIRON["BASE"]) + 3)
      sub(/[)]$/, "", tier)
      if (tier ~ "^(" ENVIRON["RE"] ")$") out = out (out == "" ? "" : ", ") tier
    }
    END { print out }'
}

# Prints the line of listing $2 for the model of line $1 at tier $3.
_tier_sibling() {
  local base
  base="$(_model_name "$1" | tr '[:upper:]' '[:lower:]' | sed -E "s/ [(]($EFFORT_TIER_RE)[)]$//")"
  printf '%s\n' "$2" | WANT="$base ($3)" awk -F '\t' '
    NF >= 2 && tolower($2) == ENVIRON["WANT"] { print; exit }'
}

# Applies effort $3 to tiered model line $1 using listing $2: prints the
# sibling line at that tier (or $1 itself when untiered or already there).
# Returns 1, printing nothing, when the model has no such tier.
_apply_effort_tier() {
  local line="$1" models="$2" effort="$3" tier sibling
  tier="$(_model_tier "$line")"
  if [ -z "$effort" ] || [ -z "$tier" ] || [ "$tier" = "$effort" ]; then
    printf '%s' "$line"; return 0
  fi
  sibling="$(_tier_sibling "$line" "$models" "$effort")"
  [ -n "$sibling" ] || return 1
  printf '%s' "$sibling"
}

# Recovers settings.json left patched by a killed 0.4.x run, which swapped
# the model in place instead of passing --model.
restore_orphaned_backup() {
  [ -f "$AGY_SETTINGS_SENTINEL" ] || {
    if [ -f "$AGY_SETTINGS_BACKUP" ]; then
      echo "[wrapper] note: stale backup with no sentinel; removing $AGY_SETTINGS_BACKUP" >&2
      rm -f "$AGY_SETTINGS_BACKUP"
    fi
    return 0
  }
  local pid; pid="$(head -n1 "$AGY_SETTINGS_SENTINEL" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    return 0
  fi
  if [ -f "$AGY_SETTINGS_BACKUP" ]; then
    mv "$AGY_SETTINGS_BACKUP" "$AGY_SETTINGS_FILE"
    echo "[wrapper] recovered orphaned settings backup from PID ${pid:-unknown}" >&2
  fi
  rm -f "$AGY_SETTINGS_SENTINEL"
  rm -rf "$AGY_SETTINGS_LOCKDIR"
}

# ---------------------------------------------------------------------------
# Plugin defaults (`config`), set by /agy:setup.
# File format: one `key=value` per line; unknown keys and comments are kept
# out by the writer and ignored by the reader.

CONFIG_KEYS="model mode effort sandbox print-timeout"
AGY_MODES="accept-edits auto plan"
AGY_EFFORTS="none low medium high xhigh max"

# Prints the stored value of key $1; returns 1 when unset.
config_get() {
  local key="$1" line value=""
  [ -f "$AGY_PLUGIN_CONFIG_FILE" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in "$key="*) value="${line#"$key="}" ;; esac
  done <"$AGY_PLUGIN_CONFIG_FILE"
  [ -n "$value" ] || return 1
  printf '%s' "$value"
}

# Validates value $2 for key $1 and prints its normalized form.
config_normalize() {
  local key="$1" value="$2" lc
  lc="$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')"
  case "$value" in *$'\n'*|*$'\r'*)
    echo "error: $key must be a single line" >&2; return 64 ;;
  esac
  case "$key" in
    model)
      if [ -z "$value" ]; then
        echo "error: model requires a non-empty value (e.g. pro)" >&2; return 64
      fi
      local path
      if path="$(find_agy)"; then
        # Validate now so a typo fails at setup, not on the next call. The
        # stored value stays as typed, so an alias keeps tracking the newest
        # version.
        ( resolve_model "$path" "$value" >/dev/null ) || return $?
      fi
      printf '%s' "$value" ;;
    mode)
      if ! _in_list "$lc" "$AGY_MODES"; then
        echo "error: mode must be one of: $AGY_MODES (got '$value')" >&2; return 64
      fi
      printf '%s' "$lc" ;;
    effort)
      if ! _in_list "$lc" "$AGY_EFFORTS"; then
        echo "error: effort must be one of: $AGY_EFFORTS (got '$value')" >&2; return 64
      fi
      printf '%s' "$lc" ;;
    sandbox)
      case "$lc" in
        on|true|yes|1)   printf 'on' ;;
        off|false|no|0)  printf 'off' ;;
        *) echo "error: sandbox must be on or off (got '$value')" >&2; return 64 ;;
      esac ;;
    print-timeout)
      if ! printf '%s' "$lc" | grep -Eq '^(0|([0-9]+([.][0-9]+)?(ns|us|ms|s|m|h))+)$'; then
        echo "error: print-timeout must be a duration like 90s, 10m or 1h30m, or 0 for none (got '$value')" >&2
        return 64
      fi
      printf '%s' "$lc" ;;
    *)
      echo "error: unknown setting '$key' (known: $CONFIG_KEYS)" >&2
      return 64 ;;
  esac
}

# Rewrites the config file. $1 = newline-separated `key=value` lines that
# replace or add entries, $2 = space-separated keys to drop.
_config_write() {
  local updates="$1" drops="$2" dir tmp key line value
  dir="$(dirname "$AGY_PLUGIN_CONFIG_FILE")"
  mkdir -p "$dir"
  tmp="$(mktemp "$dir/.config.XXXXXX")"
  {
    echo "# Defaults for the agy Claude Code plugin. Edit with /agy:setup."
    for key in $CONFIG_KEYS; do
      _in_list "$key" "$drops" && continue
      value=""
      while IFS= read -r line; do
        case "$line" in "$key="*) value="${line#"$key="}" ;; esac
      done <<<"$updates"
      [ -n "$value" ] || value="$(config_get "$key" || true)"
      [ -z "$value" ] || printf '%s=%s\n' "$key" "$value"
    done
  } >"$tmp"
  mv "$tmp" "$AGY_PLUGIN_CONFIG_FILE"
}

# Value of key $1 after applying the pending `key=value` lines in $2.
_pending_value() {
  local key="$1" line value=""
  while IFS= read -r line; do
    case "$line" in "$key="*) value="${line#"$key="}" ;; esac
  done <<<"$2"
  [ -n "$value" ] || value="$(config_get "$key" || true)"
  printf '%s' "$value"
}

# Refuses (exit 64) a model and effort that cannot go together, e.g. a
# tiered model with no tier for that effort. $1 = pending updates.
_check_model_effort() {
  local model effort path models line
  model="$(_pending_value model "$1")"
  effort="$(_pending_value effort "$1")"
  [ -n "$model" ] && [ -n "$effort" ] || return 0
  path="$(find_agy)" || return 0
  models="$(list_models "$path" || true)"
  [ -n "$models" ] || return 0
  line="$( (resolve_model_line "$path" "$model") 2>/dev/null)" || return 0
  if ! _apply_effort_tier "$line" "$models" "$effort" >/dev/null; then
    echo "error: $(_model_name "$line") has no '$effort' tier (available: $(_model_tiers "$line" "$models"))." >&2
    echo "       pick another effort, or another model with \`--model\`." >&2
    exit 64
  fi
}

config_show() {
  local key value path="" models="" match lc row pattern prefer description
  echo "agy plugin defaults ($AGY_PLUGIN_CONFIG_FILE)"
  for key in $CONFIG_KEYS; do
    if value="$(config_get "$key")"; then
      if [ "$key" = model ]; then
        if [ -z "$path" ] && path="$(find_agy)"; then
          models="$(list_models "$path" || true)"
        fi
        if [ -n "$models" ]; then
          match="$(_exact_match "$models" "$value")"
          lc="$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')"
          if [ -z "$match" ] && row="$(_any_alias_row "$lc")"; then
            IFS=';' read -r pattern prefer description <<<"$row"
            match="$(_newest_match "$models" "$pattern" "$prefer")"
          fi
          local effort effective
          effort="$(config_get effort || true)"
          if [ -n "$match" ] && effective="$(_apply_effort_tier "$match" "$models" "$effort")" \
              && [ "$effective" != "$match" ]; then
            value="$value  -> $(_model_name "$effective")  (tier from effort $effort)"
          elif [ -n "$match" ]; then
            value="$value  -> $(_model_name "$match")"
          else
            value="$value  -> (not available on this account)"
          fi
        fi
      fi
      printf '  %-14s %s\n' "$key" "$value"
    else
      printf '  %-14s %s\n' "$key" "(agy default)"
    fi
  done
}

cmd_config() {
  local action="${1:-show}"
  shift || true
  case "$action" in
    show|list)
      config_show ;;
    path)
      printf '%s\n' "$AGY_PLUGIN_CONFIG_FILE" ;;
    models)
      local path models=""
      if path="$(find_agy)"; then
        models="$(list_models "$path" || true)"
      fi
      print_model_table 1 "$models" ;;
    get)
      local key="${1:-}"
      if ! _in_list "$key" "$CONFIG_KEYS"; then
        echo "error: unknown setting '$key' (known: $CONFIG_KEYS)" >&2; exit 64
      fi
      config_get "$key" && echo || exit 1 ;;
    set)
      if [ $# -eq 0 ] || [ $(( $# % 2 )) -ne 0 ]; then
        echo "error: config set takes <key> <value> pairs (keys: $CONFIG_KEYS)" >&2
        exit 64
      fi
      # Validate every pair before writing any, so a bad value changes nothing.
      local updates="" key value norm rc
      while [ $# -gt 0 ]; do
        key="$1"; value="$2"; shift 2
        rc=0; norm="$(config_normalize "$key" "$value")" || rc=$?
        [ "$rc" -eq 0 ] || exit "$rc"
        updates="${updates}${key}=${norm}"$'\n'
      done
      _check_model_effort "$updates"
      _config_write "$updates" ""
      config_show ;;
    unset)
      if [ $# -eq 0 ]; then
        echo "error: config unset takes one or more keys (keys: $CONFIG_KEYS)" >&2; exit 64
      fi
      local key
      for key in "$@"; do
        if ! _in_list "$key" "$CONFIG_KEYS"; then
          echo "error: unknown setting '$key' (known: $CONFIG_KEYS)" >&2; exit 64
        fi
      done
      _config_write "" "$*"
      config_show ;;
    reset)
      rm -f "$AGY_PLUGIN_CONFIG_FILE"
      config_show ;;
    *)
      echo "error: unknown config action '$action' (show | get | set | unset | reset | models | path)" >&2
      exit 64 ;;
  esac
}

# Prints the value of flag $1 in args $2.. (`--flag v` or `--flag=v`).
_arg_value() {
  local flag="$1"; shift
  while [ $# -gt 0 ]; do
    case "$1" in
      "$flag=")  return 0 ;;
      "$flag="*) printf '%s' "${1#"$flag="}"; return 0 ;;
      "$flag")   [ $# -ge 2 ] && printf '%s' "$2"; return 0 ;;
    esac
    shift
  done
  return 0
}

# True when the agy-native args $2.. already carry flag $1.
_args_have_flag() {
  local flag="$1" a; shift
  for a in "$@"; do
    case "$a" in "$flag"|"$flag="*) return 0 ;; esac
  done
  return 1
}

# Fills DEFAULT_FLAGS with agy flags for the stored defaults. A default is
# skipped when the call already passes that flag. $1 = agy path,
# $2 = "mode" to include the mode default (images skip it: plan mode would
# keep agy from saving the file), $3.. = the call's agy-native args.
DEFAULT_FLAGS=()
build_default_flags() {
  local path="$1" with_mode="$2" value line rc effort_native effort_default effort
  local effort_in_model=0
  shift 2
  DEFAULT_FLAGS=()
  effort_native="$(_arg_value --effort "$@" | tr '[:upper:]' '[:lower:]')"
  effort_default="$(config_get effort || true)"
  if value="$(config_get model)" && ! _args_have_flag --model "$@"; then
    require_model_support "$path"
    rc=0; line="$(resolve_model_line "$path" "$value")" || rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "error: the default model '$value' from $AGY_PLUGIN_CONFIG_FILE could not be used." >&2
      echo "       pick another with \`/agy:setup --model <alias>\`, or pass --model for this call." >&2
      exit "$rc"
    fi
    # A tiered model ("Gemini Neon (High)") carries its own effort: agy
    # rejects a different --effort. Switch to the tier the effort asks for.
    effort="${effort_native:-$effort_default}"
    if [ -n "$effort" ] && [ -n "$(_model_tier "$line")" ]; then
      local models sibling
      models="$(list_models "$path" || true)"
      if ! sibling="$(_apply_effort_tier "$line" "$models" "$effort")"; then
        echo "error: $(_model_name "$line") (default model '$value') has no '$effort' tier (available: $(_model_tiers "$line" "$models"))." >&2
        echo "       change it with \`/agy:setup --effort <tier>\` or \`/agy:setup --model <alias>\`." >&2
        exit 64
      fi
      line="$sibling"
      effort_in_model=1
    fi
    DEFAULT_FLAGS+=(--model "$(_model_arg "$line")")
  fi
  if [ "$with_mode" = mode ] && value="$(config_get mode)" && ! _args_have_flag --mode "$@"; then
    DEFAULT_FLAGS+=(--mode "$value")
  fi
  # The default effort is skipped when the model's tier carries it, and when
  # the call names its own model (that model's tier is the user's choice).
  if [ -n "$effort_default" ] && [ "$effort_in_model" -eq 0 ] \
      && ! _args_have_flag --effort "$@" && ! _args_have_flag --model "$@"; then
    DEFAULT_FLAGS+=(--effort "$effort_default")
  fi
  if [ "$(config_get sandbox || true)" = on ] && ! _args_have_flag --sandbox "$@"; then
    DEFAULT_FLAGS+=(--sandbox)
  fi
  if value="$(config_get print-timeout)" && ! _args_have_flag --print-timeout "$@"; then
    DEFAULT_FLAGS+=(--print-timeout "$value")
  fi
}

cmd_ask() {
  local model_alias=""
  local model_flag_seen=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --model)
        model_flag_seen=1
        # `shift 2` on a one-arg list would `set -e`-exit silently; handle
        # the empty case so model_value_error prints the real error.
        if [ $# -ge 2 ]; then
          model_alias="$2"; shift 2
        else
          shift
        fi ;;
      --model=*)
        model_flag_seen=1
        model_alias="${1#--model=}"
        shift ;;
      --)        shift; break ;;
      *)         break ;;
    esac
  done
  # Check the value before the prompt so `ask --model` reports the flag.
  if [ "$model_flag_seen" -eq 1 ] && [ -z "$model_alias" ]; then
    model_value_error
  fi
  local prompt="${1:-}"
  shift || true
  if [ -z "$prompt" ]; then
    echo "error: ask requires a prompt argument" >&2
    exit 64
  fi
  local path
  path="$(require_ready)"
  local model_args=()
  if [ "$model_flag_seen" -eq 1 ]; then
    require_model_support "$path"
    local model
    model="$(resolve_model "$path" "$model_alias")"
    model_args=(--model "$model")
    # An explicit --model wins over the stored default.
    build_default_flags "$path" mode --model "$@"
  else
    build_default_flags "$path" mode "$@"
  fi
  # `${a[@]+...}`: bash 3.2 treats an empty array as unset under `set -u`.
  "$path" ${model_args[@]+"${model_args[@]}"} \
    ${DEFAULT_FLAGS[@]+"${DEFAULT_FLAGS[@]}"} -p "$prompt" "$@"
}

cmd_review() {
  local focus="${1:-Please review the following diff for correctness, edge cases, security issues, and style.}"
  local path
  path="$(require_ready)"
  local repo_dir="${CLAUDE_PROJECT_DIR:-$PWD}"
  local diff
  diff="$(git -C "$repo_dir" diff HEAD 2>/dev/null || true)"
  if [ -z "$diff" ]; then
    diff="$(git -C "$repo_dir" diff 2>/dev/null || true)"
  fi
  if [ -z "$diff" ]; then
    echo "error: no git diff found in $repo_dir. Stage or make changes first." >&2
    exit 1
  fi
  local full
  full=$(printf '%s\n\nDiff:\n```diff\n%s\n```\n' "$focus" "$diff")
  build_default_flags "$path" mode
  "$path" ${DEFAULT_FLAGS[@]+"${DEFAULT_FLAGS[@]}"} -p "$full"
}

cmd_image() {
  local description=""
  local name=""
  local output=""
  local positional=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --name)
        if [ $# -ge 2 ]; then
          name="$2"; shift 2
        else
          echo "error: --name requires a value (e.g. --name coffee_cup)" >&2
          exit 64
        fi ;;
      --name=*)
        name="${1#--name=}"
        if [ -z "$name" ]; then
          echo "error: --name= requires a non-empty value" >&2
          exit 64
        fi
        shift ;;
      --output)
        if [ $# -ge 2 ]; then
          output="$2"; shift 2
        else
          echo "error: --output requires a path (e.g. --output /tmp/out.png)" >&2
          exit 64
        fi ;;
      --output=*)
        output="${1#--output=}"
        if [ -z "$output" ]; then
          echo "error: --output= requires a non-empty path" >&2
          exit 64
        fi
        shift ;;
      --)        shift; positional+=("$@"); break ;;
      *)         positional+=("$1"); shift ;;
    esac
  done
  description="${positional[*]:-}"
  if [ -z "$description" ]; then
    echo "error: image requires a description" >&2
    exit 64
  fi
  local agy_path
  agy_path="$(require_ready)"

  local name_clause=""
  if [ -n "$name" ]; then
    name_clause=" Save the image with name \"${name}\"."
  fi
  local prompt
  prompt="Use your built-in generate_image tool to create the following image. Description: ${description}.${name_clause}

After the tool returns, you MUST end your reply with a single line in this exact format (no quotes, no markdown, nothing after it):
IMAGE_PATH: <absolute filesystem path to the saved image>

The IMAGE_PATH line is required — the calling wrapper parses it to locate the file."

  build_default_flags "$agy_path" no-mode
  local response rc
  response="$("$agy_path" ${DEFAULT_FLAGS[@]+"${DEFAULT_FLAGS[@]}"} -p "$prompt" 2>&1)" || rc=$?
  rc="${rc:-0}"
  printf '%s\n' "$response"

  local src
  src="$(printf '%s' "$response" \
    | sed -n 's/^[[:space:]]*IMAGE_PATH:[[:space:]]*//p' \
    | tail -n1)"

  # Fallback when the model skips the marker line.
  if [ -z "$src" ] || [ ! -f "$src" ]; then
    src="$(printf '%s' "$response" \
      | grep -oE '/[^[:space:]]+\.(png|jpg|jpeg|webp)' \
      | head -n1)"
  fi

  if [ -n "$src" ] && [ -f "$src" ]; then
    echo
    echo "[wrapper] generated: $src"
    if [ -n "$output" ]; then
      cp "$src" "$output"
      echo "[wrapper] copied to: $output"
    fi
  else
    echo
    echo "[wrapper] warning: agy did not include an IMAGE_PATH line and no image path was found in its reply." >&2
    echo "[wrapper]          if --output was requested, the copy was skipped." >&2
  fi
  return "$rc"
}

cmd_help() {
  cat <<'HELP'
/agy:* commands (Claude Code plugin for the Antigravity CLI)

Slash commands
  /agy:setup [--model A] [--mode M] [--effort E] [--sandbox on|off]
             [--timeout D] [--unset KEY] [--reset]
                                        Verify agy install + auth (offers install if
                                        missing) and set the plugin's default model,
                                        mode, effort, sandbox and timeout.
  /agy:ask [--model A] <prompt>         One-shot prompt; returns agy's response verbatim.
  /agy:delegate [--background] [--model A] <task>
                                        Hand a task to the agy:runner subagent.
  /agy:research [--background] [--model A] <topic>
                                        Deep-research investigation via agy:runner.
  /agy:review [focus]                   Send current `git diff` to agy for review.
  /agy:image [--name S] [--output P] <description>
                                        Generate an image via agy's built-in tool.
  /agy:help                             This help.

Model selection (--model)
HELP
  local path models=""
  if path="$(find_agy)"; then
    models="$(list_models "$path" || true)"
  fi
  print_model_table 1 "$models"
  cat <<'HELP'

How --model works
  The wrapper reads the model list from `agy models` at call time, resolves
  the alias to the newest matching version, and passes it to agy as
  `--model <id>` (or the display name when the list has no ids) for that
  call only. The default model you picked in the agy TUI is left untouched.

  Family aliases match any Gemini/Claude family in the listing, including
  code names: `neon` = newest Gemini Neon (High), `carbon-low`, `opus-medium`.

  Names or ids that `agy models` does not list fail with exit 64, and so do
  aliases whose model family your account does not offer. When Google
  rotates model versions, aliases follow without a plugin update.

  Requires agy 1.2.0 or newer.

Defaults (set with /agy:setup)
  Stored in the plugin's own file; agy's own settings are left alone. Every call
  uses them unless it passes its own flag (--model before the prompt, or
  agy-native --mode/--effort/--sandbox/--print-timeout after it). A default
  model alias is resolved at call time like --model. When that model has
  effort tiers ("Gemini Neon (High)"), the effort picks the tier instead of
  being passed as --effort, which agy would reject. /agy:image does not
  apply the default mode.
HELP
  config_show
  cat <<'HELP'

Underlying CLI
  Run `agy --help` for agy's own flags and `agy models` for the models
  available to your account.
HELP
}

main() {
  restore_orphaned_backup 2>/dev/null || true

  case "${1:-}" in
    check)              cmd_check ;;
    ask)     shift;     cmd_ask "$@" ;;
    review)  shift;     cmd_review "$@" ;;
    image)   shift;     cmd_image "$@" ;;
    config)  shift;     cmd_config "$@" ;;
    help|-h|--help|"")  cmd_help ;;
    *)                  echo "error: unknown subcommand '$1'" >&2; cmd_help >&2; exit 64 ;;
  esac
}

# Skip dispatch when sourced (lets unit tests call functions directly).
if [ "${BASH_SOURCE[0]:-}" = "${0:-}" ]; then
  main "$@"
fi
