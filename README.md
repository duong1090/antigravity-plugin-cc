# agy — Antigravity CLI plugin for Claude Code

Use Google's [Antigravity CLI (`agy`)](https://antigravity.google/) from
inside Claude Code. Delegate tasks to the `agy:runner` subagent, run quick
prompts, or get a second-opinion code review — without leaving your editor.

This plugin is for Claude Code users who already use (or want to start using)
Antigravity and want a smooth way to call it from the workflow they already
have. Intentionally small: no Node runtime, no broker, no review-gate hook —
just Bash and `agy`.

## What you get

- **`/agy:setup [--model <alias>] [--mode <mode>] [--effort <level>] [--sandbox on|off] [--timeout <duration>]`**
  — verify `agy` is installed and authenticated (can install it for you if
  it is missing) and set the plugin's default model, mode, reasoning effort,
  sandbox and timeout. With no flags it asks.
- **`/agy:ask [--model <alias>] <prompt>`** — one-shot prompt through `agy -p`;
  returns the raw response.
- **`/agy:delegate [--background] [--model <alias>] <task>`** — hand a task
  to the `agy:runner` subagent. `--background` for long jobs.
- **`/agy:research [--background] [--model <alias>] <topic>`** — delegate a
  deep-research investigation; wraps the topic in a structured prompt and
  routes through `agy:runner`.
- **`/agy:image <description>`** — generate an image with `agy`'s built-in
  `generate_image` tool (Imagen under the hood). Optional `--name` and
  `--output`.
- **`/agy:review [focus]`** — ask Antigravity to review your current
  `git diff`.
- **`/agy:help`** — show all commands, supported `--model` aliases, and
  the models your `agy` currently offers.
- **`agy:runner` subagent** — thin forwarding wrapper around the Antigravity
  CLI; available as `subagent_type: "agy:runner"` for programmatic
  delegation.

## Requirements

- **Claude Code** with plugin-marketplace support
  (`/plugin marketplace add …`).
- **Antigravity CLI (`agy`)** installed locally. `/agy:setup` can install it
  on first run. `--model` needs `agy` 1.2.0 or newer.
- **Auth** for `agy`: either OAuth cached in the system keyring (after one
  interactive run of `agy`) or `ANTIGRAVITY_API_KEY` exported in your shell.
- **Bash** and **git** in `PATH`. macOS, Linux, or WSL.

## Install

In Claude Code, run these three slash commands in order:

```text
/plugin marketplace add simplybychris/antigravity-plugin-cc
/plugin install agy@antigravity-cc
/reload-plugins
```

Then verify everything is wired up:

```text
/agy:setup
```

If `agy` is missing, `/agy:setup` offers to install it via the official
installer:

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
```

If `agy` is installed but not logged in, run `agy` once interactively in your
terminal to complete OAuth — or export `ANTIGRAVITY_API_KEY`.

## Usage

### Ask a quick question

```text
/agy:ask explain the difference between Go channels and Rust async in one paragraph
```

Returns Antigravity's response verbatim.

### Delegate a task to the `agy:runner` subagent

```text
/agy:delegate refactor the SQL queries in src/db/queries.go to use prepared statements
```

For long tasks, run in the background and let Claude Code notify you when it
finishes:

```text
/agy:delegate --background investigate why integration tests are flaky in CI
```

You can also delegate by talking to Claude:

```text
Ask agy to look at this file and suggest a simpler design.
```

The plugin's selection rules route through the `agy:runner` subagent
automatically.

### Review the current diff

Stage or make some changes, then:

```text
/agy:review
/agy:review focus on error handling and concurrency safety
```

### Pick a specific model

```text
/agy:delegate --model sonnet fix the off-by-one in pagination
/agy:delegate --model pro write a high-coverage test for the cache layer
/agy:ask --model opus "explain Go's escape analysis"
```

Supported aliases: `flash-low`, `flash-medium`, `flash`, `pro-low`, `pro`,
`sonnet`, `opus`, `gpt-oss`. Each alias resolves at call time to the newest
matching model listed by `agy models`, so new Gemini or Claude versions are
picked up without a plugin update. Any model name or id from `agy models`
(e.g. `"Gemini 3.8 Flash (High)"`) is also accepted. Run `/agy:help` to see
what each alias resolves to on your account. The model list depends on the
account: if a family is missing (some accounts have no Gemini Pro model),
its alias exits with an error and the list of models you can use. On a
version tie `sonnet` and `opus` pick the Thinking or High variant.

Family aliases cover the rest, including accounts where `agy models` lists
Gemini under code names ("Gemini Neon (High)", "Gemini Carbon (Low)"), which
the `flash`/`pro` aliases do not match. Use the family word, lowercase:

```text
/agy:ask --model neon "…"          # newest Gemini Neon, High tier
/agy:ask --model carbon-low "…"    # Gemini Carbon (Low)
/agy:ask --model opus-medium "…"   # Claude Opus, Medium tier
```

A bare family prefers High; `<family>-<tier>` takes `low`, `medium` (`med`),
`high`, `xhigh` or `thinking`. `/agy:help` lists the families your account
offers and their tiers.

If no `--model` is given, the wrapper uses the default set with
`/agy:setup` (see [Set defaults](#set-defaults)), and without one `agy`
uses whatever the TUI is currently set to, stored in
`~/.gemini/antigravity-cli/settings.json`. Project-local
`AGENTS.md` and `GEMINI.md` files are read directly by `agy` and unaffected
by this plugin.

### Set defaults

```text
/agy:setup                                   # asks for model, mode, effort, sandbox
/agy:setup --model opus --mode plan --effort high
/agy:setup --sandbox on --timeout 10m
/agy:setup --unset mode                      # back to agy's own default
/agy:setup --reset                           # clear all plugin defaults
```

| Setting   | Values                                                         | agy flag          |
|-----------|----------------------------------------------------------------|-------------------|
| model     | any `--model` alias, or a name/id from `agy models`            | `--model`         |
| mode      | `accept-edits`, `auto`, `plan`                                 | `--mode`          |
| effort    | `none`, `low`, `medium`, `high`, `xhigh`, `max`                | `--effort`        |
| sandbox   | `on`, `off`                                                    | `--sandbox`       |
| timeout   | a duration (`90s`, `10m`, `1h30m`); `0` waits until done       | `--print-timeout` |

Defaults apply to `/agy:ask`, `/agy:delegate`, `/agy:research`,
`/agy:review` and `/agy:image` (which skips `mode`, since plan mode would
keep agy from saving the image). A per-call flag wins: `--model` before the
prompt, or an agy-native `--mode`/`--effort`/`--sandbox`/`--print-timeout`
after it. On accounts where models come in effort tiers ("Gemini Neon
(Medium)"), agy refuses an `--effort` that differs from the model's tier,
so the effort picks the tier instead: `--model neon --effort medium` runs
Gemini Neon (Medium), and an effort the model has no tier for is refused at
setup. A per-call `--model` keeps the tier it names. A default model alias
is resolved at call time like `--model`,
so it keeps following new versions; if it stops resolving, calls fail with
a hint to run `/agy:setup --model <alias>`.

The values live in the plugin's own file,
`${XDG_CONFIG_HOME:-~/.config}/agy-plugin-cc/config` (override the path
with `AGY_PLUGIN_CONFIG`). `agy`'s `settings.json` is never written, so the
TUI keeps its own settings. `/agy:help` shows the current defaults.

### Delegate a deep research investigation

```text
/agy:research what's the current state of WebGPU support across browsers in 2026?
/agy:research --background --model opus survey post-quantum signature schemes used in TLS
```

The command wraps your topic in a research-oriented preamble (background,
key findings, caveats, sources) and delegates to `agy:runner`. Long
investigations work well in `--background`.

### Generate an image

```text
/agy:image a minimalist dark-mode login mockup, blue accent color
/agy:image --name hero --output ./assets/hero.png isometric illustration of a developer at a desk
```

Triggers `agy`'s built-in `generate_image` tool. The image is written to
the Antigravity artifacts dir (e.g.
`~/.gemini/antigravity-cli/brain/<uuid>/<name>.png`). Pass `--output` if
you want the wrapper to copy it next to your project.

## How it works

Under the hood, the plugin is a thin wrapper around your local `agy` install:

```
Claude Code  →  /agy:*  →  agy:runner subagent  →  agy-run.sh  →  agy -p "..."
```

- The plugin does **not** ship its own Antigravity runtime — it uses your
  local `agy` binary, your local auth, and your local config.
- The wrapper script
  ([`plugins/agy/scripts/agy-run.sh`](./plugins/agy/scripts/agy-run.sh))
  handles binary discovery, auth detection, and exit codes.
- The `agy:runner` subagent is a *forwarder*: it invokes the wrapper exactly
  once per request and returns Antigravity's output verbatim. No
  reinterpretation.

## Configuration

`agy` stores its preferences (selected model, theme, telemetry, trusted
workspaces) in `~/.gemini/antigravity-cli/settings.json`. Project-local
`AGENTS.md` / `GEMINI.md` files are read directly by `agy`. This plugin
doesn't override or shadow any of that — drop config files where `agy`
expects them and they'll be picked up.

The `--model <alias>` flag on `/agy:ask`, `/agy:delegate`, and `/agy:research`
is passed to `agy`'s own `--model` flag for that call only, so the TUI's
selected model stays as it is. Defaults from `/agy:setup` are passed the
same way, as flags on each call. This needs `agy` 1.2.0 or newer; run
`agy update` if the wrapper reports that your `agy` is too old.

## FAQ

### Do I need an Antigravity subscription?

You need whatever account `agy` accepts: Google AI Pro, Ultra, Code Assist
Standard/Enterprise, or an enterprise GCP project. See the
[Antigravity docs](https://antigravity.google/docs/cli-overview) for details.

### Does this plugin send data anywhere other than what `agy` sends?

No. The plugin runs `agy` locally over a Bash wrapper. The wrapper only reads
filesystem paths and your shell environment. Your prompts go directly to
Google through `agy`'s normal channels.

### Can I keep using Antigravity outside this plugin?

Yes — the plugin uses your local install. Running `agy` directly in a
terminal keeps working exactly as before.

### Why a subagent instead of just a slash command?

Subagents in Claude Code can run in the background and report back when
finished. That is the workflow you want when you "hand this off to another
model and keep working" — which is the whole point of delegating to `agy`.

## Development

```bash
bash tests/agy-run.test.sh
```

The tests run the wrapper against a stub `agy` binary in a temporary `HOME`,
so they never touch your real install or settings.

## Inspiration

Inspired by
[`openai/codex-plugin-cc`](https://github.com/openai/codex-plugin-cc), which
does the same thing for Codex. This plugin is intentionally smaller.

## License

[MIT](./LICENSE).
