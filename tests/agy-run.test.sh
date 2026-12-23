#!/usr/bin/env bash
# Tests for plugins/agy/scripts/agy-run.sh, run against a stub `agy` binary.
# Usage: bash tests/agy-run.test.sh

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WRAPPER="$ROOT/plugins/agy/scripts/agy-run.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/agy" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "${STUB_VERSION:-agy 1.4.10}"; exit 0 ;;
  models)
    echo "Fetching available models..." >&2
    if [ -n "${STUB_MODELS_FAIL:-}" ]; then
      echo "error: unknown command \"models\"" >&2
      exit 2
    fi
    cat "$STUB_MODELS_FILE"
    exit 0 ;;
esac
printf '%s\n' "$@" > "$STUB_ARGS_FILE"
echo "stub-response"
STUB
chmod +x "$WORK/bin/agy"

MODELS_NAMES="$WORK/models-names.txt"
cat > "$MODELS_NAMES" <<'EOF'
Gemini 3.8 Flash (High)
Gemini 3.8 Flash (Medium)
Gemini 3.8 Flash (Low)
Gemini 3.7 Flash (High)
Gemini 3.7 Flash (Medium)
Gemini 3.7 Flash (Low)
Gemini 3.6 Flash (High)
Gemini 3.6 Flash (Medium)
Gemini 3.6 Flash (Low)
Gemini 3.1 Pro (High)
Gemini 3.1 Pro (Low)
Claude Sonnet 4.6 (Thinking)
Claude Opus 4.6 (Thinking)
GPT-OSS 120B (Medium)
EOF

MODELS_IDS="$WORK/models-ids.txt"
printf '%s\t%s\n' \
  "gemini-3.8-flash-high" "Gemini 3.8 Flash (High)" \
  "gemini-3.8-flash-medium" "Gemini 3.8 Flash (Medium)" \
  "gemini-3.8-flash-low" "Gemini 3.8 Flash (Low)" \
  "claude-sonnet-4-6" "Claude Sonnet 4.6 (Thinking)" \
  "claude-opus-4-6-thinking" "Claude Opus 4.6 (Thinking)" \
  "gpt-oss-120b-medium" "GPT-OSS 120B (Medium)" > "$MODELS_IDS"

MODELS_CRLF="$WORK/models-crlf.txt"
sed 's/$/\r/' "$MODELS_IDS" > "$MODELS_CRLF"

MODELS_TIES="$WORK/models-ties.txt"
cat > "$MODELS_TIES" <<'EOF'
Claude Opus 4.6
Claude Opus 4.6 (Thinking)
GPT-OSS 120B (Low)
GPT-OSS 120B (Medium)
EOF

MODELS_NEWER="$WORK/models-newer.txt"
cat > "$MODELS_NEWER" <<'EOF'
Gemini 3.9 Flash (High)
Gemini 3.10 Flash (High)
Gemini 3.2 Pro (High)
Gemini 3.1 Pro (High)
Claude Opus 4.6 (Thinking)
Claude Opus 5 (Thinking)
EOF

# Code-named Gemini families and Claude tiers, as agy 1.6 lists them.
MODELS_CODENAMES="$WORK/models-codenames.txt"
printf '%s\t%s\n' \
  "gemini-4-neon-high" "Gemini Neon (High)" \
  "gemini-4-neon-xhigh" "Gemini Neon (XHigh)" \
  "gemini-4-neon-medium" "Gemini Neon (Medium)" \
  "gemini-4-neon-low" "Gemini Neon (Low)" \
  "gemini-4-carbon-medium" "Gemini Carbon (Medium)" \
  "gemini-4-carbon-low" "Gemini Carbon (Low)" \
  "gemini-pro-orchestrator" "Orchestrator (Carbon)" \
  "claude-opus-5-5-low" "Claude Opus 5.5 (Low)" \
  "claude-opus-5-5-medium" "Claude Opus 5.5 (Medium)" \
  "claude-opus-5-5-high" "Claude Opus 5.5 (High)" \
  "claude-sonnet-5-5-low" "Claude Sonnet 5.5 (Low)" \
  "claude-sonnet-5-5-high" "Claude Sonnet 5.5 (High)" > "$MODELS_CODENAMES"

PASS=0
FAIL=0
OUT=""
ERR=""
RC=0

run_wrapper() {
  local home="$WORK/home"
  rm -rf "$home" "$WORK/args"
  mkdir -p "$home/.gemini/antigravity-cli"
  printf '{\n  "model": "Gemini 3.8 Flash (Medium)"\n}\n' > "$home/.gemini/antigravity-cli/settings.json"
  [ -z "${SETUP_HOME:-}" ] || "$SETUP_HOME" "$home/.gemini/antigravity-cli"
  [ -n "${KEEP_CONFIG:-}" ] || rm -f "$WORK/plugin-config"
  RC=0
  OUT="$(env HOME="$home" PATH="$WORK/bin:$PATH" ANTIGRAVITY_API_KEY=test \
    AGY_PLUGIN_CONFIG="$WORK/plugin-config" \
    STUB_ARGS_FILE="$WORK/args" STUB_MODELS_FILE="${MODELS_FILE:-$MODELS_NAMES}" \
    STUB_VERSION="${AGY_VERSION:-agy 1.4.10}" STUB_MODELS_FAIL="${MODELS_FAIL:-}" \
    bash "$WRAPPER" "$@" 2>"$WORK/stderr")" || RC=$?
  ERR="$(cat "$WORK/stderr")"
}

passed_args() {
  [ -f "$WORK/args" ] && cat "$WORK/args"
}

check() {
  local name="$1"; shift
  if "$@"; then
    PASS=$((PASS + 1))
    echo "ok   - $name"
  else
    FAIL=$((FAIL + 1))
    echo "FAIL - $name"
    echo "       rc=$RC"
    echo "       stdout: $(printf '%s' "$OUT" | head -n 5 | tr '\n' '|')"
    echo "       stderr: $(printf '%s' "$ERR" | head -n 5 | tr '\n' '|')"
    echo "       agy args: $(passed_args | tr '\n' '|')"
  fi
}

called_with_model() {
  local expected="$1"
  [ "$RC" -eq 0 ] || return 1
  [ "$(passed_args)" = "$(printf '%s\n' --model "$expected" -p "hello")" ]
}

not_called() {
  [ ! -f "$WORK/args" ]
}

exited() {
  [ "$RC" -eq "$1" ]
}

stderr_has() {
  case "$ERR" in *"$1"*) return 0 ;; esac
  return 1
}

stdout_has() {
  case "$OUT" in *"$1"*) return 0 ;; esac
  return 1
}

stdout_lacks() {
  case "$OUT" in *"$1"*) return 1 ;; esac
  return 0
}

test_flash_resolves_to_newest_listed_version() {
  run_wrapper ask --model flash hello
  called_with_model "Gemini 3.8 Flash (High)"
}

test_flash_tiers_resolve() {
  run_wrapper ask --model flash-low hello
  called_with_model "Gemini 3.8 Flash (Low)" || return 1
  run_wrapper ask --model FLASH-MED hello
  called_with_model "Gemini 3.8 Flash (Medium)"
}

test_tab_separated_listing_passes_id() {
  MODELS_FILE="$MODELS_IDS" run_wrapper ask --model opus hello
  called_with_model "claude-opus-4-6-thinking"
}

test_crlf_listing() {
  MODELS_FILE="$MODELS_CRLF" run_wrapper ask --model sonnet hello
  called_with_model "claude-sonnet-4-6"
}

test_ties_prefer_thinking_and_medium() {
  MODELS_FILE="$MODELS_TIES" run_wrapper ask --model opus hello
  called_with_model "Claude Opus 4.6 (Thinking)" || return 1
  MODELS_FILE="$MODELS_TIES" run_wrapper ask --model gpt-oss hello
  called_with_model "GPT-OSS 120B (Medium)"
}

test_versions_compare_numerically() {
  MODELS_FILE="$MODELS_NEWER" run_wrapper ask --model flash hello
  called_with_model "Gemini 3.10 Flash (High)" || return 1
  MODELS_FILE="$MODELS_NEWER" run_wrapper ask --model pro hello
  called_with_model "Gemini 3.2 Pro (High)" || return 1
  MODELS_FILE="$MODELS_NEWER" run_wrapper ask --model opus hello
  called_with_model "Claude Opus 5 (Thinking)"
}

test_display_name_passes_through() {
  run_wrapper ask --model "Gemini 3.7 Flash (Low)" hello
  called_with_model "Gemini 3.7 Flash (Low)"
}

test_display_name_is_case_insensitive() {
  run_wrapper ask --model "claude opus 4.6 (thinking)" hello
  called_with_model "Claude Opus 4.6 (Thinking)"
}

test_model_id_passes_through() {
  MODELS_FILE="$MODELS_IDS" run_wrapper ask --model GEMINI-3.8-FLASH-HIGH hello
  called_with_model "gemini-3.8-flash-high"
}

test_display_name_maps_to_id() {
  MODELS_FILE="$MODELS_IDS" run_wrapper ask --model "Gemini 3.8 Flash (Low)" hello
  called_with_model "gemini-3.8-flash-low"
}

test_backslash_escapes_are_literal() {
  run_wrapper ask --model 'Gemini 3.8 Flash \050High\051' hello
  exited 64 && not_called
}

test_equals_form() {
  run_wrapper ask --model=pro-low hello
  called_with_model "Gemini 3.1 Pro (Low)"
}

test_retired_model_is_rejected() {
  run_wrapper ask --model "Gemini 3.5 Flash (High)" hello
  exited 64 && not_called && stderr_has "Gemini 3.8 Flash (High)"
}

test_unknown_alias_is_rejected() {
  run_wrapper ask --model flsh hello
  exited 64 && not_called && stderr_has "flsh"
}

test_alias_list_is_not_an_alias() {
  run_wrapper ask --model flash,flash-high hello
  exited 64 && not_called
}

test_alias_without_listed_model_is_rejected() {
  MODELS_FILE="$MODELS_IDS" run_wrapper ask --model pro hello
  exited 64 && not_called && stderr_has "pro"
}

test_empty_model_value_is_rejected() {
  run_wrapper ask --model= hello
  exited 64 && not_called && stderr_has "non-empty" || return 1
  run_wrapper ask --model
  exited 64 && not_called && stderr_has "non-empty"
}

test_no_model_flag_calls_agy_plainly() {
  run_wrapper ask hello
  exited 0 && [ "$(passed_args)" = "$(printf '%s\n' -p hello)" ]
}

test_extra_args_follow_prompt() {
  run_wrapper ask --model flash hello --sandbox
  exited 0 && [ "$(passed_args)" = "$(printf '%s\n' --model "Gemini 3.8 Flash (High)" -p hello --sandbox)" ]
}

test_settings_file_is_not_modified() {
  run_wrapper ask --model opus hello
  exited 0 || return 1
  [ "$(cat "$WORK/home/.gemini/antigravity-cli/settings.json")" = "$(printf '{\n  "model": "Gemini 3.8 Flash (Medium)"\n}')" ] \
    && [ ! -e "$WORK/home/.gemini/antigravity-cli/settings.json.agy-plugin.bak" ]
}

test_agy_older_than_1_2_is_rejected() {
  AGY_VERSION="1.1.9" run_wrapper ask --model flash hello
  exited 1 && not_called && stderr_has "agy update" && stderr_has "1.1.9"
}

test_agy_1_2_and_newer_are_accepted() {
  AGY_VERSION="1.2.0" run_wrapper ask --model flash hello
  called_with_model "Gemini 3.8 Flash (High)" || return 1
  AGY_VERSION="agy version 1.10.0 (build abc)" run_wrapper ask --model flash hello
  called_with_model "Gemini 3.8 Flash (High)"
}

test_unparseable_version_is_not_blocking() {
  AGY_VERSION="dev" run_wrapper ask --model flash hello
  called_with_model "Gemini 3.8 Flash (High)"
}

test_listing_failure_rejects_alias() {
  MODELS_FAIL=1 run_wrapper ask --model flash hello
  exited 1 && not_called && stderr_has "agy models"
}

test_listing_failure_passes_full_name_through() {
  MODELS_FAIL=1 run_wrapper ask --model "Gemini 3.9 Flash (High)" hello
  called_with_model "Gemini 3.9 Flash (High)"
}

test_help_shows_live_resolution() {
  MODELS_FILE="$MODELS_IDS" run_wrapper help
  exited 0 \
    && stdout_has "Gemini 3.8 Flash (High)" \
    && stdout_has "gemini-3.8-flash-high" \
    && stdout_lacks "3.5 Flash" \
    && stdout_lacks "settings.json"
}

test_image_without_description() {
  run_wrapper image
  exited 64 && stderr_has "image requires a description"
}

leave_dead_patch() {
  cp "$1/settings.json" "$1/settings.json.agy-plugin.bak"
  printf '{\n  "model": "Claude Opus 4.6 (Thinking)"\n}\n' > "$1/settings.json"
  printf '%s\n%s\n' 2147483646 "Claude Opus 4.6 (Thinking)" > "$1/.agy-plugin.patched"
  mkdir -p "$1/.agy-plugin.lock"
}

leave_live_patch() {
  leave_dead_patch "$1"
  printf '%s\n%s\n' "$$" "Claude Opus 4.6 (Thinking)" > "$1/.agy-plugin.patched"
}

leave_backup_only() {
  printf 'stale\n' > "$1/settings.json.agy-plugin.bak"
}

settings_model_is() {
  grep -q "\"model\": \"$1\"" "$WORK/home/.gemini/antigravity-cli/settings.json"
}

test_recovers_settings_from_killed_0_4_run() {
  local dir="$WORK/home/.gemini/antigravity-cli"
  SETUP_HOME=leave_dead_patch run_wrapper ask hello
  exited 0 && settings_model_is "Gemini 3.8 Flash (Medium)" \
    && [ ! -e "$dir/settings.json.agy-plugin.bak" ] \
    && [ ! -e "$dir/.agy-plugin.patched" ] \
    && [ ! -e "$dir/.agy-plugin.lock" ]
}

test_leaves_settings_of_running_0_4_call() {
  local dir="$WORK/home/.gemini/antigravity-cli"
  SETUP_HOME=leave_live_patch run_wrapper ask hello
  exited 0 && settings_model_is "Claude Opus 4.6 (Thinking)" \
    && [ -e "$dir/settings.json.agy-plugin.bak" ] \
    && [ -e "$dir/.agy-plugin.patched" ]
}

test_removes_backup_without_sentinel() {
  SETUP_HOME=leave_backup_only run_wrapper ask hello
  exited 0 && settings_model_is "Gemini 3.8 Flash (Medium)" \
    && [ ! -e "$WORK/home/.gemini/antigravity-cli/settings.json.agy-plugin.bak" ]
}

test_help_without_listing() {
  MODELS_FAIL=1 run_wrapper help
  exited 0 && stdout_has "flash" && stdout_has "agy models" && stdout_lacks "3.5 Flash"
}

# --- family aliases ---------------------------------------------------------

test_opus_and_sonnet_prefer_high_tier() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model opus hello
  called_with_model "claude-opus-5-5-high" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model sonnet hello
  called_with_model "claude-sonnet-5-5-high"
}

test_family_alias_prefers_high() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model NEON hello
  called_with_model "gemini-4-neon-high"
}

test_family_alias_without_high_takes_a_listed_tier() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model carbon hello
  exited 0 && case "$(passed_args)" in *gemini-4-carbon-*) ;; *) false ;; esac
}

test_family_tier_aliases() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model neon-xhigh hello
  called_with_model "gemini-4-neon-xhigh" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model neon-med hello
  called_with_model "gemini-4-neon-medium" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model opus-low hello
  called_with_model "claude-opus-5-5-low" || return 1
  run_wrapper ask --model opus-thinking hello
  called_with_model "Claude Opus 4.6 (Thinking)"
}

test_family_alias_with_unlisted_tier_is_rejected() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model carbon-high hello
  exited 64 && not_called && stderr_has "carbon" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model neon-turbo hello
  exited 64 && not_called
}

test_vendor_word_is_not_a_family() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model gemini hello
  exited 64 && not_called
}

test_old_gemini_aliases_fail_on_codename_listing() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper ask --model pro hello
  exited 64 && not_called && stderr_has "neon"
}

test_help_lists_families() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper help
  exited 0 && stdout_has "Family aliases" \
    && stdout_has "neon (tiers: high, xhigh, medium, low)" \
    && stdout_has "Gemini Neon (High)" \
    && stdout_has "opus (tiers: low, medium, high)" \
    && stdout_lacks "orchestrator (tiers"
}

test_config_accepts_family_alias() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model neon
  exited 0 && stdout_has "neon  -> Gemini Neon (High)" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello
  called_with --model gemini-4-neon-high -p hello
}

# --- plugin defaults (config / /agy:setup) --------------------------------

# Runs the wrapper with the plugin config left from the previous call.
run_kept() {
  KEEP_CONFIG=1 run_wrapper "$@"
}

called_with() {
  [ "$RC" -eq 0 ] || return 1
  [ "$(passed_args)" = "$(printf '%s\n' "$@")" ]
}

test_config_show_when_empty() {
  run_wrapper config show
  exited 0 && stdout_has "model          (agy default)" && stdout_has "plugin-config"
}

test_config_set_and_get() {
  run_wrapper config set model pro mode PLAN effort High sandbox true print-timeout 10m
  exited 0 && stdout_has "pro  -> Gemini 3.1 Pro (High)" || return 1
  run_kept config get mode
  exited 0 && [ "$OUT" = plan ] || return 1
  run_kept config get sandbox
  exited 0 && [ "$OUT" = on ] || return 1
  run_kept config get effort
  exited 0 && [ "$OUT" = high ]
}

test_config_rejects_bad_values_and_writes_nothing() {
  run_wrapper config set mode plan effort turbo
  exited 64 && stderr_has "effort must be one of" && [ ! -e "$WORK/plugin-config" ] || return 1
  run_wrapper config set mode yolo
  exited 64 && stderr_has "mode must be one of" || return 1
  run_wrapper config set print-timeout soon
  exited 64 && stderr_has "duration" || return 1
  run_wrapper config set colour blue
  exited 64 && stderr_has "unknown setting" || return 1
  run_wrapper config set mode
  exited 64
}

test_config_rejects_unknown_model() {
  run_wrapper config set model flsh
  exited 64 && stderr_has "flsh" && [ ! -e "$WORK/plugin-config" ]
}

test_config_stores_alias_not_resolved_name() {
  run_wrapper config set model flash
  exited 0 || return 1
  run_kept config get model
  [ "$OUT" = flash ]
}

test_defaults_are_applied_to_ask() {
  run_wrapper config set model flash mode plan effort high sandbox on print-timeout 5m
  run_kept ask hello
  called_with --model "Gemini 3.8 Flash (High)" --mode plan --sandbox --print-timeout 5m -p hello || return 1
  run_wrapper config set model "Gemini 3.1 Pro (High)" mode plan effort high
  run_kept ask hello
  called_with --model "Gemini 3.1 Pro (High)" --mode plan -p hello
}

test_explicit_model_beats_default() {
  run_wrapper config set model flash effort low
  run_kept ask --model opus hello
  called_with --model "Claude Opus 4.6 (Thinking)" -p hello
}

test_native_flags_beat_defaults() {
  run_wrapper config set mode plan effort high sandbox on print-timeout 5m
  run_kept ask hello --mode auto --effort=low --sandbox=false --print-timeout 0
  called_with -p hello --mode auto --effort=low --sandbox=false --print-timeout 0
}

test_native_model_flag_beats_default_model() {
  run_wrapper config set model flash
  run_kept ask hello --model x
  called_with -p hello --model x
}

test_sandbox_off_passes_nothing() {
  run_wrapper config set sandbox off
  run_kept ask hello
  called_with -p hello
}

# agy rejects --effort with a tiered model id unless they agree, so an
# effort switches a tiered default model to its sibling at that tier.
test_default_effort_picks_model_tier() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model neon effort medium
  exited 0 && stdout_has "Gemini Neon (Medium)  (tier from effort medium)" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello
  called_with --model gemini-4-neon-medium -p hello
}

test_native_effort_picks_default_model_tier() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model opus effort medium
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello --effort low
  called_with --model claude-opus-5-5-low -p hello --effort low || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello --effort=HIGH
  called_with --model claude-opus-5-5-high -p hello --effort=HIGH
}

test_effort_without_default_model_is_passed() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set effort high
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello
  called_with --effort high -p hello
}

test_effort_with_untiered_default_model_is_passed() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model gemini-pro-orchestrator effort high
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello
  called_with --model gemini-pro-orchestrator --effort high -p hello
}

test_explicit_model_keeps_its_tier() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model neon effort low
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask --model neon-xhigh hello
  called_with --model gemini-4-neon-xhigh -p hello || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello --model x --effort high
  called_with -p hello --model x --effort high
}

test_config_rejects_missing_effort_tier() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model carbon effort xhigh
  exited 64 && stderr_has "no 'xhigh' tier" && stderr_has "medium, low" \
    && [ ! -e "$WORK/plugin-config" ] || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model carbon
  MODELS_FILE="$MODELS_CODENAMES" run_kept config set effort max
  exited 64 && stderr_has "Gemini Carbon" || return 1
  MODELS_FILE="$MODELS_CODENAMES" run_kept config get effort
  exited 1
}

test_missing_tier_at_call_time_fails_clearly() {
  MODELS_FILE="$MODELS_CODENAMES" run_wrapper config set model carbon
  MODELS_FILE="$MODELS_CODENAMES" run_kept ask hello --effort xhigh
  exited 64 && not_called && stderr_has "no 'xhigh' tier"
}

test_unset_and_reset() {
  run_wrapper config set mode plan effort high
  run_kept config unset mode
  exited 0 && stdout_has "mode           (agy default)" || return 1
  run_kept ask hello
  called_with --effort high -p hello || return 1
  run_kept config reset
  exited 0 && [ ! -e "$WORK/plugin-config" ] || return 1
  run_kept ask hello
  called_with -p hello
}

test_stale_default_model_fails_clearly() {
  run_wrapper config set model pro
  MODELS_FILE="$MODELS_IDS" run_kept ask hello
  exited 64 && not_called && stderr_has "default model 'pro'" && stderr_has "/agy:setup"
}

test_default_model_respects_version_check() {
  run_wrapper config set model flash
  AGY_VERSION="1.1.9" run_kept ask hello
  exited 1 && not_called && stderr_has "agy update"
}

test_image_skips_default_mode() {
  run_wrapper config set mode plan effort low
  run_kept image a cat
  [ "$(head -n 3 "$WORK/args")" = "$(printf '%s\n' --effort low -p)" ]
}

test_help_shows_defaults() {
  run_wrapper config set effort max
  run_kept help
  exited 0 && stdout_has "/agy:setup" && stdout_has "effort         max"
}

test_defaults_do_not_touch_agy_settings() {
  run_wrapper config set model opus mode plan
  run_kept ask hello
  exited 0 && [ "$(cat "$WORK/home/.gemini/antigravity-cli/settings.json")" = "$(printf '{\n  "model": "Gemini 3.8 Flash (Medium)"\n}')" ]
}

for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
  check "${t#test_}" "$t"
done

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
