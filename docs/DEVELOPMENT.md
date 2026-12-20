# UsageBar development

[User guide](../README.md) · [한국어 사용 안내](../README.ko.md)

## Project layout

| Path | Role |
| --- | --- |
| `src/UsageBar.applescript` | Stay-open AppKit applet with the status item, menu, scheduler, preferences, localization, and PNG renderers. |
| `src/UsageFetch.applescript` | Foundation-based collector with CLI discovery, source adapters, row normalization, and cache writes. |
| `build.applescript` | Compiles the applet and its fetcher, configures the bundle, signs it ad hoc, and installs it. |
| `tests/test_fetch.applescript` | Verifies source parsing, normalized rows, error isolation, the cache, lock ownership, and command deadlines. |
| `tests/test_ui.applescript` | Verifies refresh decisions, filtering, icon and summary selection logic, and localized menu text. |
| `tools/preview.applescript` | Renders menu and icon PNGs from the compiled UI. |
| `docs/images/` | Screenshots used in the two READMEs. |

The project uses AppleScript and AppleScriptObjC with Foundation and AppKit. Scripts invoke macOS tools through inline `do shell script` commands. The app bundle needs no separate Python or shell helper files.

## Collector, cache, and UI

The app launches the bundled `Contents/Resources/fetch.scpt` in a background `osascript` process. The collector takes a lock, samples the time once, and reads Claude, Codex, and Agy in that order. Claude provides the snapshot fields in the [user guide](../README.md#claude). Codex live data uses `result.rateLimits`, with `primary` and `secondary` windows containing `usedPercent`, `windowDurationMins`, and `resetsAt`. Fallback log entries use `timestamp` and `payload.rate_limits`, where the window fields are `used_percent`, `window_minutes`, and `resets_at`. The Agy adapter converts tab-separated remaining percentages to usage and parses optional ISO 8601 resets.

The collector atomically writes `~/Library/Caches/UsageBar/usage.json`. The UI reads that file when its modification time changes, including through a one-second poll while the menu is open. It filters absent agents and localizes and formats the neutral values at display time. The UI clears its fetching indicator when it loads new cache data or the fetch indicator exceeds 60 seconds. The worker has its own command deadlines and can still finish and update the cache after the indicator clears.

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
| `label` | string | Neutral window label such as `5h`, `7d`, `2d`, or `90m`. `?` means unknown duration and an empty string denotes an error row. |
| `used` | number | Used percentage clamped to 0–100, set to 0 for an expired window, or `-1` on errors. |
| `remaining` | number | `100 - used` for a quota window, or `-1` on errors. |
| `pace` | number | Expected remaining percentage if usage is even, calculated as time left divided by window duration, multiplied by 100 and capped at 100. `-1` means unavailable, including errors, unknown or expired resets, invalid durations, and resets more than one window plus 60 seconds away. |
| `state` | string | `crit` at 5% or less remaining, `warn` otherwise at 15% or less or below a known pace, `ok` for other valid rows, or `error`. |
| `reset` | number | Reset timestamp. `0` is the sentinel for unknown resets and error rows. |
| `reset_expired` | boolean | True if a known reset was at or before the collection time. False for unknown resets and error rows. |
| `age` | number | Snapshot age at collection, with negative differences clamped to 0. Claude uses `captured_at`, Codex fallback uses the log event timestamp, and Codex live and Agy use the collection time. `-1` means unknown or error. |
| `error` | string | Neutral error code from the table below, or empty for valid rows. |
| `error_detail` | string | Exit status as text for `cli_error`, a validation code for some `read_failed` rows, or empty. |
| `absent` | boolean | True for a missing CLI. The UI hides its quota rows and bars and disables its icon selection. |

### Error codes and details

| `error` | `error_detail` | When emitted |
| --- | --- | --- |
| `not_installed` | empty | The CLI lookup failed, or the Agy invocation returned status 127. |
| `no_snapshot` | empty | The Claude snapshot could not be read as UTF-8 or was missing. |
| `unreadable_snapshot` | empty | Claude's snapshot could not be decoded or its top-level `captured_at` and `rate_limits` fields could not be read. |
| `no_data` | empty | Claude had neither supported window, or Codex produced no rows after trying live data and fallback. |
| `timeout` | empty | The Agy invocation returned status 143, the status used for deadlines. Codex live timeouts use the log fallback. |
| `cli_error` | exit status | The Agy invocation failed with a status other than 127 or 143. |
| `unparsed` | empty | Agy output contained no recognizable rows. |
| `read_failed` | empty | An exception escaped the source adapter during collection. This is also the UI's fallback for an unrecognized or missing cache error code. |
| `read_failed` | `invalid_usage` | Usage was missing or was not numeric. |
| `read_failed` | `invalid_reset` | A supplied normalized reset value was not numeric. |
| `read_failed` | `invalid_window` | A supplied Codex window duration was not numeric. |

### Collection guarantees

- **Deadline and cleanup.** Codex live collection has a 20-second deadline and Agy has 60 seconds. The supervisor watches the command's process group, sends TERM at the deadline, waits up to about two seconds, and sends KILL if needed. It reports the deadline as status 143 even when escalation was needed. Codex tries the rollout logs after a failed live command.
- **Lock owner token.** The persistent `fetch.lock.guard` serializes the lock directory's acquisition, recovery, and release through `lockf`. Each owner records a UUID in `fetch.lock/owner`. The collector returns `busy` if it cannot acquire the lock, and recovery replaces locks older than 180 seconds. A late release from the former owner leaves the new owner's lock intact.
- **Per-source isolation.** Each adapter runs inside its own error handler. A source exception becomes an error row while other sources continue to collect. Validation failures in individual Claude or Codex windows yield error rows without discarding valid sibling windows.
- **Expired windows.** A reset at or before the sampled collection time yields 100% remaining, no pace tick, and `reset_expired: true`. The UI shows a reset-awaiting-update label. For older caches without the flag, the UI infers that label by comparing `reset` with `updated`.

## Localization

The `localizedStrings` record in `src/UsageBar.applescript` stores translations in English and Korean order. To add a string, add a key with both translations and read it through `my tr("key")`. Keep stable labels, states, and error codes in the collector. Use `windowText`, `resetText`, `ageText`, and `errorText` for display formatting.

To add a language, add its preference code to `LANGUAGE_CHOICES` and its `language_<code>` menu label to the string table. Add translations in a consistent position for every key. Update `languageFor` for explicit overrides and system language detection, `tr` for the table position, and `fmtDate` for the corresponding locale. Update the preview language list and the UI tests for automatic selection, menu labels, and formatting. Automatic selection currently checks the first value from `NSLocale.preferredLanguages()` for a Korean prefix and falls back to English.

## Build, test, and preview

Run these commands from the project root.

```sh
osascript build.applescript
osascript tests/test_fetch.applescript
osascript tests/test_ui.applescript
osascript tools/preview.applescript
```

The build replaces the build and installed app bundles. It configures `LSUIElement` and the bundle ID `local.usagebar.UsageBar`, signs the app ad hoc, and migrates the former bundle's defaults if the new domain is absent. The tests load the compiled scripts from the build bundle and report the number of checks or fail with a list of mismatches.

The preview writes four menu images (`menu-light-en.png`, `menu-dark-en.png`, `menu-light-ko.png`, and `menu-dark-ko.png`) and `icons.png` to `build/preview/`. Pass an output directory as an optional argument to change the destination. The menu images use the existing usage cache. The icon sheet uses synthetic quota values and shows the four icon styles plus both pace variants in color and monochrome. The script renders without opening the menu or fetching fresh data. Review the rendered content for personal data before sharing it.

## AppleScript and AppKit pitfalls

- Avoid bare variable names such as `st`, `left`, `by`, `bounds`, `info`, `data`, `result`, `off`, and `base`. AppleScript and imported frameworks can treat them as keywords or terminology. Use descriptive names for local variables and pipe escapes for fields or selectors that need them, such as `|result|` and `|bounds|()`.
- In a script using `use framework`, coerce the path in the call to load a compiled script, as in `load script (scriptPath as POSIX file)`.
- For menu previews, save the item view, detach it with `setView:(missing value)`, and then add it to the preview container. AppKit's menu item manages the view while it is attached.
- AppleScript text comparisons are case-insensitive by default. `prefChoice` relies on this to normalize saved values to the spelling in its allowed list, such as `agy` to `Agy`. When case matters, use an explicit `considering case` block.
