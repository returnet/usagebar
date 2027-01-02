# UsageBar development

[User guide](../README.md) · [한국어 사용 안내](../README.ko.md)

## Project layout

| Path | Role |
| --- | --- |
| `src/UsageBar.applescript` | Stay-open AppKit applet with the status item, menu, scheduler, preferences, localization, and PNG renderers. |
| `src/UsageFetch.applescript` | Foundation-based collector with CLI discovery, source adapters, row normalization, and cache writes. |
| `build.applescript` | Compiles the applet and its fetcher, configures the bundle, signs it ad hoc, and installs it. |
| `tests/test_fetch.applescript` | Verifies source parsing, normalized rows, error isolation, the cache, lock ownership, and command deadlines. |
| `tests/test_ui.applescript` | Verifies refresh scheduling and worker lifecycle, filtering, icon and summary selection, localized menu text, and rendering from real cache files. |
| `tests/test_build.sh` | Checks the bundled app icon, signing, failed-build recovery, concurrent installs, and bundle path matching in temporary directories. |
| `tools/preview.applescript` | Renders menu and icon PNGs from the compiled UI. |
| `tools/make-icon.applescript` | Renders the app icon at each iconset size. Run `osascript tools/make-icon.applescript` to regenerate the assets. |
| `assets/` | Contains the bundled `UsageBar.icns` icon and its 1024-pixel PNG preview. |
| `docs/images/` | Screenshots used in the two READMEs. |

The project uses AppleScript and AppleScriptObjC with Foundation and AppKit. Scripts invoke macOS tools through inline `do shell script` commands. The app bundle needs no separate Python or shell helper files.

## Collector, cache, and UI

The app launches the bundled `Contents/Resources/fetch.scpt` in a background `osascript` process. The collector takes a lock, samples the time once, and reads Claude, Codex, and Agy. `startReads` launches the three CLIs together, and each adapter then picks up its own command's output in that order. Claude live data (`claudeLiveRows`) comes from `usage_report.rate_limits.limits` in the `stream-json` output of `claude -p /usage`, checked with Claude Code 2.1.352. It uses kinds `session` (5h) and `weekly_all` (7d). `--safe-mode` skips hooks, plugins and MCP servers, and `--no-session-persistence` writes no session log. On failure the collector reads the snapshot fields in the [user guide](../README.md#claude), unless the previously published rows are newer (`keepClaudeRows`). Codex live data uses `result.rateLimits`, with `primary` and `secondary` windows containing `usedPercent`, `windowDurationMins`, and `resetsAt`. For fallback, the collector scans complete JSONL records in the final 2,000,000 bytes of each of the five most recently modified rollout files. It selects the newest parsed `timestamp` among `payload.type == "token_count"` events with at least one usable window. Fractional seconds and UTC offsets count when ordering events. Future captures have unknown age. The window fields in `payload.rate_limits` are `used_percent`, `window_minutes`, and `resets_at`. The Agy adapter converts tab-separated remaining percentages to usage and parses optional ISO 8601 resets.

Desktop apps are a fallback for a missing CLI, never a second source. `cliCommand` returns the CLI name when PATH has it, and otherwise the quoted path of the copy bundled in the app (`appBinary`, `APP_FOLDERS`). Checked with ChatGPT 26.1218 (`codex-cli/bin/codex`), Claude 20.3155 and Antigravity 2.43.1.

- Claude's bundled CLI has no login of its own unless the user signed it in. After a failed read, `claude-app-signed-out` in the cache folder pauses it for 15 minutes. `claudeStoredRows` then takes the newer of the status line snapshot and the last sample in the app's `plan-usage-history.json` (`t` in milliseconds, `u.fh` and `u.sd` as used percentages, no reset times). It skips the history when the snapshot is at most 10 minutes old. A sample older than a window's length is dropped for that window.
- `agyAppRows` runs Antigravity's `language_server` with a random token in `ANTIGRAVITY_SERVER_CSRF_TOKEN`, as the app does, and posts to `RetrieveUserQuotaSummary` and `GetUserStatus` on 127.0.0.1. `--gemini_dir` points into the cache folder and is kept between runs, so that the server does not register a new installation each time. The login comes from the keychain, which the server reads itself. `--headless` does not use that login. `--exit_on_stdin_close` ends the server if the collector is killed. A sandbox rule keeps it from opening a browser. Never read the token of a server the app is running. The result is converted to the CLI's tab-separated format for `parseAgy`, plus a `Plan` line.
- Cost scanning covers the conversation folders of both the Agy CLI and the app, because they share one quota. A conversation in both is counted once, from the CLI folder.

The collector atomically writes `~/Library/Caches/UsageBar/usage.json`. The UI reads up to 1 MiB from a regular cache file and compares the bytes to detect changes even when the modification time is preserved. It validates changed caches before applying rows. Invalid row timing renders as unknown and usable quota stays visible. If the cache is unreadable, the menu keeps its last successful data and reports the failure. The UI filters absent agents and reports when none of the supported CLIs or apps are installed.

macOS asks for file access in UsageBar's name when a CLI it starts touches a protected folder. Agy looks for skills in places such as `~/.agents`, which can link into iCloud Drive, so every Agy command runs under `agySandbox`, which shuts off Desktop, Documents, Downloads, iCloud Drive and other cloud folders. The build also removes the unused permission descriptions that `osacompile` adds to `Info.plist`. Two calls leak on macOS 26.2, so keep them out of repeated code: every `on idle` run (about 1.3 KB, a progress object the applet never frees) and `path to home folder` (about 350 bytes). A repeating `tick:` timer does the regular work instead of `on idle`, and paths use `NSHomeDirectory()`. The UI polls for cache changes and worker exit, updates time labels, and checks for due refreshes every second while the menu is open. `prepareMenu` keeps a built menu until the rows or a value in `menuState` change, and new data builds the closed menu ahead of time. Add any new preference that changes menu items to `menuState`. Rebuilding the menu would close an open Settings submenu, so `rebuildMenu` waits until that submenu closes. It also waits while an agent is pressed or dragged. It initializes session and display state before the first background check. Refresh intervals and the indicator deadline use system uptime. Refresh requests share the tracked worker until it exits. After 60 seconds the footer reports a slow refresh, and launch errors and nonzero exits are shown separately.

Icon and summary values use each agent's longest available quota window, measured from the window label. Rows tied for longest are all eligible, including weekly rows from both Agy model groups. Each bar uses its agent's lowest remaining percentage. The summary and the two percentage icons use the lowest remaining percentage overall or within the top agent.

`agentOrder` stores the agents from top to bottom and `hiddenAgents` those switched off. Unknown names are ignored and missing ones go last. Until an order is saved, the agent in the older `iconAgent` preference leads. `iconAgent()` returns the first visible, installed agent. The collector reads `hiddenAgents` and skips those agents. `allRows` keeps every cached row, and `arrangedRows` derives `usageRows` from it.

Menus pass no gesture events to a script, so `trackPointer:` checks the mouse button 20 times a second while the menu is open and hands it to `pointerStep`. A press that stays in one panel for `DRAG_HOLD` seconds starts a drag. `floatingCopy` puts a see-through picture of the panel in a window above the menu, and `followPointer` moves it at 60 Hz. The neighbour's menu item moves to the other side of the dragged one, and `endDrag` saves the order. Hidden and absent agents keep their places.

The Boolean `paceDelta` preference defaults to false. **Show vs. pace** is enabled for **Lowest %** and **Top agent %**. With it enabled, the icon picks the smallest unrounded `remaining - pace` among eligible rows with known pace, then rounds for display. If no eligible row has a pace, the icon displays absolute remaining. The summary shows the same row as the icon (`heroIndex` uses `percentSelection`), always with its absolute remaining.

### Cache schema

Timestamps are Unix epoch seconds. Durations and ages are in seconds unless specified otherwise.

| Top-level field | Type | Meaning |
| --- | --- | --- |
| `updated` | number | Time sampled at the start of collection, after the lock is acquired. |
| `rows` | array of objects | Quota rows and source errors, in collector order. |

| Row field | Type | Meaning |
| --- | --- | --- |
| `group` | string | Collector group, one of `Claude`, `Codex`, `agy`, `agy Gemini`, or `agy Claude/GPT`. |
| `agent` | string | Display and filtering name, one of `Claude`, `Codex`, or `Agy`. |
| `key` | string | Palette key, one of `claude`, `codex`, `agy`, or `agy2`. The summary and icons skip `agy2` rows (`countsInSummary`). |
| `sub` | string | Subheading, `Gemini` or `Claude / GPT` for Agy model groups, otherwise empty. |
| `label` | string | Neutral window label such as `5h`, `7d`, `2d`, or `90m`. `?` means unknown duration and errors use an empty string unless the Agy window is known. |
| `used` | number | Used percentage clamped to 0–100, set to 0 for an expired window, or `-1` on errors. |
| `remaining` | number | `100 - used` for a quota window, or `-1` on errors. |
| `pace` | number | Expected remaining percentage if usage is even, calculated as time left divided by window duration, multiplied by 100 and capped at 100. `-1` means unavailable, including in older caches without this field, errors, unknown or expired resets, invalid durations, and resets more than one window plus 60 seconds away. |
| `state` | string | `crit` at 5% or less remaining, `warn` otherwise at 15% or less or below a known pace, `ok` for other valid rows, or `error`. |
| `reset` | number | Reset timestamp through 9999-12-31 23:59:59 UTC. Nonpositive and out-of-range numeric resets use the unknown sentinel `0`, as do error rows. |
| `reset_expired` | boolean | True if a known reset was at or before the collection time. False for unknown resets and error rows. |
| `age` | number | Snapshot age at collection. Captures before the Unix epoch or after collection have unknown age. Claude uses `captured_at`, Codex fallback uses the log event timestamp, and Codex live and Agy use the collection time. `-1` means unknown or error. |
| `error` | string | Neutral error code from the table below, or empty for valid rows. |
| `error_detail` | string | Exit status as text for `cli_error`, a validation code for some `read_failed` rows, or empty. |
| `absent` | boolean | True when neither the CLI nor its desktop app is installed. The UI hides its quota rows and bars and disables its checkbox. |

### Optional header accounting

The refresh interval slider stores its notch, 0 to 9, in `refreshStep` (5, the normal setting, when absent or invalid). `refreshScale` looks it up in `REFRESH_SCALES` and applies it to `OPEN_COOLDOWN` and `REFRESH_INTERVAL`. Data counts as stale after 600 seconds or two scaled background intervals, whichever is longer (`staleLimit`), so long intervals do not raise false warnings.

The auto-start switch is the boolean `autoStartClaude` (off when absent). After reading quota, the collector's `autoStartClaude` sends `claudeStartCommand` when live rows show no running 5h window and weekly quota remains, then reads the quota again. The `claude-autostart` file in the cache folder holds the last attempt time; attempts are at least 900 seconds apart. The app's `autoStartFetchDue` starts the collector after the cached 5h reset even while background refresh is suppressed.

The menu's Cost analysis switch is the boolean `costAnalysis` in the app's defaults domain (on when absent). The collector reads it at the start of accounting (`costAnalysisOn`). When off, it skips log scans and publishes only `plan`.

Only the first row for each installed agent carries these optional fields. Older caches omit them and render the quota header without amounts.

| Field | Meaning |
| --- | --- |
| `plan` | Badge label, empty if unavailable. |
| `period_start` | Inclusive start in epoch seconds. The inclusive end is `updated`. |
| `api_usd`, `subscription_usd` | Unrounded numbers. A negative value means unavailable. |
| `lower_bound` | Prefix the API estimate with ≥ for unpriced models or incomplete source data. |
| `calculating` | A scan needs another refresh. Hide partial totals. |

Header accounting uses only the weekly (`7d`) row. Subtract 604,800 seconds from its reset, even when a longer window exists. For Agy, use the Gemini weekly row and count Gemini model calls only. The Claude / GPT group has its own quota and is left out. Fall back to the trailing seven days when the weekly row is missing or its reset is unavailable, expired or implies a future start. Multiply monthly USD by charged seconds divided by 2,629,800. Charged seconds are the larger of elapsed time and the weekly `used` share of 604,800 (`accountingPeriod`). The trailing fallback charges the full seven days. The README lists prices. Nonnegative numeric `claudeMonthlyUSD`, `codexMonthlyUSD` and `agyMonthlyUSD` in the app's persistent defaults domain take precedence, including for unknown tiers.

The UI looks up the weekly row separately from the first row that carries costs. It hides the multiple on fallback, on reset while the menu is open, at 98% or more unrounded weekly remaining, while calculating, for unavailable amounts or for zero subscription cost. The dollar amounts stay visible when available. Divide the unrounded values with decimal truncation to one place, using thousands separators. Only the multiple is coloured. Values below 1 use red unless marked ≥, in which case they use the secondary label colour. Values at least 1 use green.

Each agent's header and rows form one menu item on a faint rounded panel (`addSection`), with `SECTION_GAP` between panels.

Each menu build measures the widest visible API estimate, slash, subscription cost and multiple. All headers share right-aligned columns with tabular digits. A hidden multiple leaves its cell blank. The column disappears when all multiples are hidden. The calculating label spans the dollar columns. Each badge follows its own agent name at a fixed gap. If the figures cannot fit alongside every badge at 10 pt, figures of 10,000 or more are shortened by cutting digits (`compactFigure`: `$1,234,567.89` becomes `$1.23M`). If that is still too wide, all headers move their figures to a second line, still flush with the right margin, in full when they fit. The tooltip always shows full figures. Every label is a single line that ends in "…" when it does not fit (`newLabel`).

- Claude filters `subscriptionType` and `planTier` from `claude auth status --json` within a four-second deadline. Codex uses live `rateLimits.planType` or log `rate_limits.plan_type`. [Codex's subscription labels](https://github.com/openai/codex/blob/f8cc658d4616a071489aa0d2d67a04b57cb20412/codex-rs/tui/src/subscription.rs#L17-L18) identify ProLite as Pro 100 and Pro as Pro 200. [OpenAI lists their monthly prices](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers).
- The collector and menu discard cached plan names unless they start with an ASCII letter or digit and contain at most 100 ASCII letters, digits, spaces or characters from `._()+-`. The separate `agy-plan` cache has a 160-byte read limit including the check time.
- For [Google AI plans](https://gemini.google/us/subscriptions/), the collector stores only check time and last nonempty tier in `agy-plan`. It retries after 24 hours even on failure. A supervised Expect PTY starts Agy in an empty 0700 directory with per-process settings. Never send input, including Enter, since that can save trust settings. The status line command filters stdin in memory and writes only a valid `plan_tier` to the 0600 file. Expect monitors the collector and supervisor PIDs, kills and reaps the spawned process, and removes the temporary directory. A separate pipe watcher handles abrupt Expect death. The outer deadline is 15 seconds. The next lock holder removes leftover status files from earlier probes.
- Accounting runs after quota adapters. Optional failures leave quota rows intact. Each agent gets eight seconds of scanning and a 14-second hard alarm. After 29 seconds of total collection, skip launching a new Agy plan probe. After 40 seconds, defer new scans. The next refresh resumes partial scans from checksummed, atomically replaced `<agent>-tokens-v1` files (`Codex-tokens-v2`) in the cache directory. Bump the version when changing stored token semantics. Keep at least seven days for reset fallback. Prune expired events. Counted usage of a deleted log stays until it expires, because the tokens were spent. Codex requests logged while a quota window is at 100% and credits are available are skipped: they are billed to purchased credits, not the subscription. A checksum failure or a need for earlier coverage triggers a rebuild.
- JSONL cursors include device, inode, byte length, mtime, last complete newline offset and a hash sampling the beginning and checkpoint boundary. Replaced, truncated or mismatched logs are rescanned. The scanner assumes append-only logs and can miss same-inode edits in the middle of previously scanned data outside the sampled regions. Each saved event contains a timestamp, hashed identity, model ID and five counts.
- Complete malformed usage records advance the cursor and leave per-file timestamps marking the estimate as a lower bound while the affected records fall in the period. If no timestamp can be recovered, use the earlier of first observation and the end of the file's modification second. Cursors without this metadata are rebuilt. An unterminated final line waits for a newline.
- The menu never scans logs. A badge too wide for the name line shows its full text in a tooltip. A stale or unknown snapshot age gets its own line below the figures.

### Token sources and pricing

Rates in `scanUsage` are standard USD per million tokens as of 2026-12-25. Apply the entire request's tier before summing and round only for display.

- [Claude](https://platform.claude.com/docs/en/about-claude/pricing) uses assistant messages in `~/.claude/projects/**/*.jsonl`. Keep the last usage for each message ID and request ID across files. Skip synthetic responses. Split cache creation between one-hour tokens and the remaining five-minute tokens. Haiku's higher rate starts above 100,000 input plus cache read and write tokens.
- [Codex](https://developers.openai.com/api/docs/pricing) uses the same rollout pattern as quota fallback, scanning all recently changed files. Carry forward the preceding turn context model and previous cumulative usage. Ignore repeated totals and deduplicate copied events by timestamp, total and last usage. Subtract cached input from input. Output includes reasoning. Above 272,000 total input tokens apply long rates.
- [Agy](https://ai.google.dev/gemini-api/docs/pricing) reads `~/.gemini/antigravity-cli/conversations/*.db` with macOS Perl DBI/SQLite in a deferred read-only transaction. The sandbox allows writes only to the accounting state and its staging path. Use immutable reads for checkpointed databases and the writer's shared index for live WALs. Reuse unchanged database counts, rescan changed databases and active WALs, and mark inaccessible data as a lower bound.
- In Agy 1.6.1 each `gen_metadata.data` protobuf has usage at 1.4 and model at 1.19. Match the usage bytes to `steps.metadata` field 9 and take field 7's completion timestamp (seconds and nanos), falling back to field 1's start. Count 1.4.2 uncached input, 1.4.3 output including thinking, and 1.4.5 cache reads. A matched headless run agreed in all three totals and thinking tokens. Ignore the mirrored usage at 1.17.2. Field 1.4.4 was absent on sampled Claude calls, so a nonzero value signals an unknown component. Skip `claude-` and `gpt-` models. Gemini has no length tiers and `gemini-4-neon-d` has no listed price.

### Error codes and details

| `error` | `error_detail` | When emitted |
| --- | --- | --- |
| `not_installed` | empty | The CLI and desktop app lookups failed, including a repeated lookup after Agy exits with status 127. |
| `no_snapshot` | empty | The Claude snapshot file was missing. |
| `unreadable_snapshot` | empty | The Claude snapshot was unreadable, exceeded 1 MiB, was not a regular UTF-8 JSON file, or lacked numeric `captured_at` and object `rate_limits`. |
| `signed_out` | empty | The Antigravity app's server had no login. |
| `no_data` | empty | Claude had neither supported window, the Claude app was installed without usable history and there was no CLI, or Codex produced no rows after trying live data and fallback. |
| `timeout` | empty | The Agy supervisor reached its deadline. Codex live timeouts use the log fallback. |
| `cli_error` | exit status | The installed Agy command failed. Child exits 127 and 143 retain their status. |
| `unparsed` | empty | Agy output contained no recognizable rows. |
| `read_failed` | empty | An exception escaped the source adapter, or Codex fallback failed to read its logs and had no usable event. This is also the UI's fallback for an unrecognized or missing cache error code. |
| `read_failed` | `invalid_usage` | Usage was missing or was not numeric, or an Agy remaining percentage was missing, malformed or outside 0–100. |
| `read_failed` | `invalid_reset` | A supplied normalized reset value was not numeric. |
| `read_failed` | `invalid_window` | A supplied Codex duration was outside 1–2,147,483,647 whole minutes or had a nonnumeric type. A missing or null duration has the label `?`. |

### Collection guarantees

- **Deadline and cleanup.** Codex live collection has a 20-second deadline and Agy has 60 seconds, or 25 through the Antigravity app. Snapshot reads and rollout scans each have a five-second deadline. The supervisor waits for both stdout EOF and the command’s exit. It rejects more than 1 MiB of stdout with status 65. For Codex it keeps stdin open until the top-level numeric request ID 2 receives a result or error, the server exits, or the deadline expires. A nonzero server exit invalidates a reply. On timeout the supervisor sends TERM to the process group, waits up to about two seconds, and sends KILL if needed. It reports the deadline as status 143 even when escalation was needed. Codex tries the rollout logs after a failed live command.
- **Lock owner token.** The persistent `fetch.lock.guard` serializes acquisition, recovery, publication and release through `lockf`. Each owner records a UUID in `fetch.lock/owner`. Contention returns `busy`. Lock I/O errors fail the collection. Recovery replaces locks older than 180 seconds or dated in the future. The collector checks the UUID and renames its complete JSON under the same guard. A superseded collector skips publication and release.
- **Per-source isolation.** Each adapter runs inside its own error handler. A source exception becomes an error row while other sources continue to collect. Each malformed Claude or Codex window and each recognized Agy window with an invalid percentage yields its own error row. Valid siblings retain their quota. Agy keeps a usable percentage when its reset is missing or malformed and reports the reset as unknown.
- **Missing Claude 5h window.** Claude Code drops `five_hour` from its status line data once that window resets, until the next response. When a snapshot has only the weekly window, the collector carries the 5h row over from the previous cache and applies the expired-window rule below.
- **Expired windows.** A reset at or before the sampled collection time yields 100% remaining, no pace tick, and `reset_expired: true`. The UI also shows the reset-awaiting-update label as soon as a cached reset time passes. Its countdown uses the current time, and the displayed quota retains the last collected value until the cache is refreshed.

## Localization

The `localizedStrings` record in `src/UsageBar.applescript` stores translations in English and Korean order. To add a string, add a key with both translations and read it through `my tr("key")`. Keep stable labels, states, and error codes in the collector. Use `windowText`, `resetText`, `ageText`, and `errorText` for display formatting.

To add a language, add its preference code to `LANGUAGE_CHOICES` and its `language_<code>` menu label to the string table. Add translations in a consistent position for every key. Update `languageFor` for explicit overrides and system language detection, `tr` for the table position, and `fmtDate` for the corresponding locale. Update the preview language list and the UI tests for automatic selection, menu labels, and formatting. Automatic selection currently checks the first value from `NSLocale.preferredLanguages()` for a Korean prefix and falls back to English.

## Build, test, and preview

Run these commands from the project root.

```sh
osascript build.applescript
sh tests/test_build.sh
osascript tests/test_fetch.applescript
osascript tests/test_ui.applescript
osascript tools/preview.applescript
```

Pass an optional install directory with `osascript build.applescript "/path/to/Applications"`. The default invocation installs to `~/Applications` and migrates the former bundle's defaults if the new domain is absent.

Builds run one at a time per user. The script sets `LSUIElement` and the bundle ID `local.usagebar.UsageBar`, signs the app ad hoc, and verifies both staged bundles before publishing them with atomic renames. If the app at the install path is running, the script waits for it to quit, then replaces and relaunches that copy. If relaunch fails, the script restores the previous app and tries to launch it again. The fetcher and UI tests load compiled scripts from the build bundle. The build test creates its own source and install directories.

The preview writes four menu images (`menu-light-en.png`, `menu-dark-en.png`, `menu-light-ko.png`, and `menu-dark-ko.png`) and `icons.png` to `build/preview/`. Pass an output directory as an optional argument to change the destination. The menu images use the existing usage cache, or the `usage.json` given as a second argument. Use made-up figures there for published screenshots. The icon sheet uses synthetic quota values and shows the four icon styles plus both pace variants in color and monochrome. The script renders without opening the menu or fetching fresh data. Review the rendered content for personal data before sharing it.

## AppleScript and AppKit pitfalls

- Avoid bare variable names such as `st`, `left`, `by`, `bounds`, `info`, `data`, `result`, `off`, and `base`. AppleScript and imported frameworks can treat them as keywords or terminology. Use descriptive names for local variables and pipe escapes for fields or selectors that need them, such as `|result|` and `|bounds|()`.
- In a script using `use framework`, coerce the path in the call to load a compiled script, as in `load script (scriptPath as POSIX file)`.
- For menu previews, save the item view, detach it with `setView:(missing value)`, and then add it to the preview container. AppKit's menu item manages the view while it is attached.
- AppleScript text comparisons are case-insensitive by default. `prefChoice` relies on this to normalize saved values to the spelling in its allowed list, such as `agy` to `Agy`. When case matters, use an explicit `considering case` block.
