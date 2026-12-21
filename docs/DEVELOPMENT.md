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

The app launches the bundled `Contents/Resources/fetch.scpt` in a background `osascript` process. The collector takes a lock, samples the time once, and reads Claude, Codex, and Agy in that order. Claude provides the snapshot fields in the [user guide](../README.md#claude). Codex live data uses `result.rateLimits`, with `primary` and `secondary` windows containing `usedPercent`, `windowDurationMins`, and `resetsAt`. For fallback, the collector scans complete JSONL records in the final 2,000,000 bytes of each of the five most recently modified rollout files. It selects the newest parsed `timestamp` among `payload.type == "token_count"` events with at least one usable window. Fractional seconds and UTC offsets count when ordering events. Future captures have unknown age. The window fields in `payload.rate_limits` are `used_percent`, `window_minutes`, and `resets_at`. The Agy adapter converts tab-separated remaining percentages to usage and parses optional ISO 8601 resets.

The collector atomically writes `~/Library/Caches/UsageBar/usage.json`. The UI reads up to 1 MiB from a regular cache file and compares the bytes to detect changes even when the modification time is preserved. It validates changed caches before applying rows. Invalid row timing renders as unknown and usable quota stays visible. If the cache is unreadable, the menu keeps its last successful data and reports the failure. The UI filters absent agents and reports when none of the supported CLIs are installed.

The UI polls for cache changes and worker exit, updates time labels, and checks for due refreshes every second while the menu is open. It initializes session and display state before the first background check. Refresh intervals and the indicator deadline use system uptime. Refresh requests share the tracked worker until it exits. After 60 seconds the footer reports a slow refresh, and launch errors and nonzero exits are shown separately.

Icon and summary values use each agent's longest available quota window, measured from the window label. Rows tied for longest are all eligible, including weekly rows from both Agy model groups. Each bar uses its agent's lowest remaining percentage. The summary and the two percentage icons use the lowest remaining percentage overall or within the selected agent.

The Boolean `paceDelta` preference defaults to false. **Show vs. pace** is enabled for **Lowest %** and **Selected agent %**. With it enabled, the icon picks the smallest unrounded `remaining - pace` among eligible rows with known pace, then rounds for display. If no eligible row has a pace, the icon displays absolute remaining. The summary continues to use absolute remaining.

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
| `key` | string | Palette key, one of `claude`, `codex`, `agy`, or `agy2`. |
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
| `absent` | boolean | True for a missing CLI. The UI hides its quota rows and bars and disables its icon selection. |

### Error codes and details

| `error` | `error_detail` | When emitted |
| --- | --- | --- |
| `not_installed` | empty | The CLI lookup failed, including a repeated lookup after Agy exits with status 127. |
| `no_snapshot` | empty | The Claude snapshot file was missing. |
| `unreadable_snapshot` | empty | The Claude snapshot was unreadable, exceeded 1 MiB, was not a regular UTF-8 JSON file, or lacked numeric `captured_at` and object `rate_limits`. |
| `no_data` | empty | Claude had neither supported window, or Codex produced no rows after trying live data and fallback. |
| `timeout` | empty | The Agy supervisor reached its deadline. Codex live timeouts use the log fallback. |
| `cli_error` | exit status | The installed Agy command failed. Child exits 127 and 143 retain their status. |
| `unparsed` | empty | Agy output contained no recognizable rows. |
| `read_failed` | empty | An exception escaped the source adapter, or Codex fallback failed to read its logs and had no usable event. This is also the UI's fallback for an unrecognized or missing cache error code. |
| `read_failed` | `invalid_usage` | Usage was missing or was not numeric, or an Agy remaining percentage was missing, malformed or outside 0–100. |
| `read_failed` | `invalid_reset` | A supplied normalized reset value was not numeric. |
| `read_failed` | `invalid_window` | A supplied Codex duration was outside 1–2,147,483,647 whole minutes or had a nonnumeric type. A missing or null duration has the label `?`. |

### Collection guarantees

- **Deadline and cleanup.** Codex live collection has a 20-second deadline and Agy has 60 seconds. Snapshot reads and rollout scans each have a five-second deadline. The supervisor waits for both stdout EOF and the command’s exit. It rejects more than 1 MiB of stdout with status 65. For Codex it keeps stdin open until the top-level numeric request ID 2 receives a result or error, the server exits, or the deadline expires. A nonzero server exit invalidates a reply. On timeout the supervisor sends TERM to the process group, waits up to about two seconds, and sends KILL if needed. It reports the deadline as status 143 even when escalation was needed. Codex tries the rollout logs after a failed live command.
- **Lock owner token.** The persistent `fetch.lock.guard` serializes acquisition, recovery, publication and release through `lockf`. Each owner records a UUID in `fetch.lock/owner`. Contention returns `busy`. Lock I/O errors fail the collection. Recovery replaces locks older than 180 seconds or dated in the future. The collector checks the UUID and renames its complete JSON under the same guard. A superseded collector skips publication and release.
- **Per-source isolation.** Each adapter runs inside its own error handler. A source exception becomes an error row while other sources continue to collect. Each malformed Claude or Codex window and each recognized Agy window with an invalid percentage yields its own error row. Valid siblings retain their quota. Agy keeps a usable percentage when its reset is missing or malformed and reports the reset as unknown.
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

The preview writes four menu images (`menu-light-en.png`, `menu-dark-en.png`, `menu-light-ko.png`, and `menu-dark-ko.png`) and `icons.png` to `build/preview/`. Pass an output directory as an optional argument to change the destination. The menu images use the existing usage cache. The icon sheet uses synthetic quota values and shows the four icon styles plus both pace variants in color and monochrome. The script renders without opening the menu or fetching fresh data. Review the rendered content for personal data before sharing it.

## AppleScript and AppKit pitfalls

- Avoid bare variable names such as `st`, `left`, `by`, `bounds`, `info`, `data`, `result`, `off`, and `base`. AppleScript and imported frameworks can treat them as keywords or terminology. Use descriptive names for local variables and pipe escapes for fields or selectors that need them, such as `|result|` and `|bounds|()`.
- In a script using `use framework`, coerce the path in the call to load a compiled script, as in `load script (scriptPath as POSIX file)`.
- For menu previews, save the item view, detach it with `setView:(missing value)`, and then add it to the preview container. AppKit's menu item manages the view while it is attached.
- AppleScript text comparisons are case-insensitive by default. `prefChoice` relies on this to normalize saved values to the spelling in its allowed list, such as `agy` to `Agy`. When case matters, use an explicit `considering case` block.
