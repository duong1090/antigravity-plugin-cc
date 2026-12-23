---
description: Verify the Antigravity CLI (`agy`) is installed and authenticated, offer to install it, and set the plugin's default model, mode, effort, sandbox and timeout
argument-hint: "[--model <alias>] [--mode accept-edits|auto|plan] [--effort none|low|medium|high|xhigh|max] [--sandbox on|off] [--timeout <duration>] [--unset <key>] [--reset]"
allowed-tools: Bash(bash:*), Bash(curl:*), AskUserQuestion
---

The user's arguments (may be empty):

```
$ARGUMENTS
```

## 1. Check the install

Run:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" check
```

Then interpret the JSON output:

- If `installed: false`, use `AskUserQuestion` once to offer installation.
  Options:
  - `Install agy now (Recommended)` — run the official installer:
    ```bash
    curl -fsSL https://antigravity.google/cli/install.sh | bash
    ```
    Then re-run the check.
  - `Skip for now` — explain that `/agy:ask`, `/agy:delegate`,
    `/agy:research`, `/agy:review` and `/agy:image` will fail until `agy`
    is installed, and stop.

- If `installed: true` but `auth: missing`, tell the user to either:
  - run `!agy` once interactively to complete OAuth (cached in the system
    keyring), **or**
  - export `ANTIGRAVITY_API_KEY` in their shell rc and reload it.

  Then continue with step 2: defaults can be stored before login.

- If `installed: true` and `auth` is `api-key` or `oauth`, report that
  everything is ready in one short line and continue with step 2.

## 2. Defaults

Defaults are stored in the plugin's own config file (never in agy's
`settings.json`) and apply to every `/agy:*` call that does not pass its own
flag. Keys and the wrapper flags they map to:

| Setup flag        | Config key      | Values                                                        |
|-------------------|-----------------|---------------------------------------------------------------|
| `--model`         | `model`         | an alias (`flash-low`, `flash-medium`, `flash`, `pro-low`, `pro`, `sonnet`, `opus`, `gpt-oss`) or any name/id from `agy models` |
| `--mode`          | `mode`          | `accept-edits`, `auto`, `plan`                                |
| `--effort`        | `effort`        | `none`, `low`, `medium`, `high`, `xhigh`, `max`               |
| `--sandbox`       | `sandbox`       | `on`, `off`                                                   |
| `--timeout`       | `print-timeout` | a duration such as `90s`, `10m`, `1h30m`; `0` waits forever   |

### 2a. Arguments were given

Translate the user's flags into **one** wrapper call, quoting each value as a
single shell argument (model names can contain spaces and parentheses):

- `--reset` → `bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" config reset`
  (run it first if combined with other flags).
- `--unset <key>` (repeatable; accepts setup flag names too, e.g.
  `--unset timeout` means `print-timeout`) →
  `bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" config unset <key> [<key>...]`
- every other flag →
  `bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" config set <key> "<value>" [<key> "<value>"...]`

Example: `/agy:setup --model opus --mode plan --timeout 10m` becomes

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" config set model "opus" mode "plan" print-timeout "10m"
```

The wrapper validates every value before writing any (a model is checked
against `agy models`, and a model with effort tiers must offer the chosen
effort: with `neon`, effort `medium` means Gemini Neon (Medium)). If it exits non-zero, show its stderr and stop:
nothing was changed. Otherwise show the table it prints as a code block.

### 2b. No arguments

Show the current defaults:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" config show
```

and the models this account offers:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/agy-run.sh" config models
```

Then use `AskUserQuestion` once, with these four questions in a single call.
In each, put the current value (from the table) in the first option's
description, and mention in the question that "Other" accepts any listed
value or `default` to clear it:

1. header `Model` — "Default model for /agy:* calls?" Options:
   `Keep current`, then three choices taken from the `config models`
   output: prefer aliases and family aliases that resolve to a model (not
   "not available"), then model ids from the "Available models" list,
   mixing families
   (e.g. one Claude, one Gemini). Show what each resolves to in its
   description. Never offer an alias marked "not available".
2. header `Mode` — "Default agent mode?" Options:
   `Keep current`, `auto`, `plan`, `accept-edits`.
3. header `Effort` — "Default reasoning effort?" Options:
   `Keep current`, `low`, `medium`, `high`.
4. header `Sandbox` — "Run agy in its sandbox by default?" Options:
   `Keep current`, `on`, `off`.

Map the answers: `Keep current` → no change; `default` (or "agy default",
"unset", "none" for model/mode/sandbox) → `config unset <key>`; anything
else → `config set <key> "<value>"`. Combine all changes into one
`config set` call (plus one `config unset` call if needed). If nothing
changed, say so in one line. Otherwise show the table the wrapper prints
as a code block. If a value is rejected, show the error and offer to try
again.

Finish with one line: per-call flags still win (`--model` before the
prompt on `/agy:ask`, `/agy:delegate`, `/agy:research`), and
`/agy:setup --timeout 10m` or `/agy:setup --reset` work without the dialog.
