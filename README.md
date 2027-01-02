[English](README.md) · [한국어](README.ko.md)

# UsageBar

UsageBar is a macOS menu bar app that shows the percentage of quota remaining for Claude, Codex, and Agy. It is written in AppleScript and AppleScriptObjC and uses macOS built-in tools.

UsageBar is an unofficial project. It is not affiliated with or endorsed by Anthropic, OpenAI or Google.

![UsageBar menu in English, dark appearance](docs/images/menu-dark-en.png)
![UsageBar menu in Korean, light appearance](docs/images/menu-light-ko.png)

## Requirements

- macOS. Developed and tested on macOS 26.2 with Apple silicon. The APIs it uses exist since macOS 10.14 Mojave, but older versions and Intel Macs are untested, and each CLI or app may need a newer macOS.
- For each agent you want to monitor, install and sign in to its CLI (`claude`, `codex` or `agy`) or its desktop app (Claude, ChatGPT or Antigravity). UsageBar looks for CLIs on its own PATH, which starts with `/opt/homebrew/bin`, `/usr/local/bin` and `~/.local/bin`. It looks for an app in `/Applications` and `~/Applications` only when that agent has no CLI. An agent with neither is hidden from quota rows and bars, and its checkbox under **Agents to show** is disabled.

## Build, install and run

UsageBar has no Xcode project or package manager. The source is plain AppleScript, and one script turns it into a normal `.app` bundle.

### 1. Build

```sh
git clone https://github.com/returnet/usagebar.git
cd usagebar
osascript build.applescript
```

You can also download the source ZIP from the [Releases](https://github.com/returnet/usagebar/releases) page and run the last command in its folder. No Apple developer account is needed. Pass on the source rather than a built app, because macOS can block an unnotarized app that was downloaded.

| Input | Output |
| --- | --- |
| `src/UsageBar.applescript` | `build/UsageBar.app`: stay-open applet, menu bar only (no Dock icon), ad-hoc signed |
| `src/UsageFetch.applescript` | `build/UsageBar.app/Contents/Resources/fetch.scpt`: the collector the app runs in the background |

The script installs the verified bundle to **`~/Applications/UsageBar.app`** (your personal Applications folder, no admin rights needed). If that installed copy is running, the script waits for it to quit and relaunches the replacement. To install elsewhere, run `osascript build.applescript "/path/to/Applications"`.

Use `build.applescript` rather than Script Editor's *Export → Application*. An export would leave out the collector, the menu-bar-only flag and the bundle id that settings are stored under.

### 2. Choose where the app lives

| Location | How | After a rebuild |
| --- | --- | --- |
| `~/Applications/UsageBar.app` (default) | Nothing to do. The build installs it here. | Replaced automatically |
| `/Applications/UsageBar.app` as a link (recommended if you want it in the shared Applications folder) | `sudo ln -s ~/Applications/UsageBar.app /Applications/UsageBar.app` | The link keeps pointing at the fresh build |
| `/Applications/UsageBar.app` as a copy | Quit UsageBar, then drag `build/UsageBar.app` onto **Applications** in Finder, or run `sudo ditto build/UsageBar.app /Applications/UsageBar.app`. Delete `~/Applications/UsageBar.app` afterwards so only one copy exists. | Copy it again after each rebuild |

Run the installed copy. The project usually sits under `~/Documents`, where macOS can ask for Documents access when running the app from `build/`. Rebuilds also replace `build/UsageBar.app`. Point any link at the installed copy as shown above.

The app is built and signed on your own Mac, so Gatekeeper does not quarantine it. `sudo` is only needed if macOS refuses to write to `/Applications`.

### 3. Run

```sh
open ~/Applications/UsageBar.app
```

You can also double-click it in Finder or launch it from Spotlight. An icon appears in the menu bar, and there is no Dock icon or window. Quit it from its menu (**Quit UsageBar**, ⌘Q). If it runs for seven days without a restart, it restarts itself, waiting until the menu is closed and no refresh is running.

### 4. Start at login

**System Settings:** open **System Settings → General → Login Items** (called **Login Items & Extensions** on some versions). Click **+** under **Open at Login** and choose `UsageBar.app` in your home folder's **Applications** folder. On Mojave, use **System Preferences → Users & Groups → Login Items**.

**Terminal:**

```sh
# add (the first run asks to let Terminal control System Events)
osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$HOME/Applications/UsageBar.app\", hidden:false}"
# check
osascript -e 'tell application "System Events" to get the name of every login item'
# remove
osascript -e 'tell application "System Events" to delete login item "UsageBar"'
```

Register the real app path (`~/Applications/UsageBar.app`, or `/Applications/UsageBar.app` if you keep a copy there), not `build/`. Rebuilds reinstall the app at the same path, so the login item does not need to be added again.

### 5. Update

Pull or edit the source, then run `osascript build.applescript` again. With a copy in `/Applications`, copy it over again afterwards.

### 6. Uninstall

1. Choose **Quit UsageBar** and remove its login item.
2. Move `~/Applications/UsageBar.app` to the Trash. Also remove `/Applications/UsageBar.app` (link or copy) and `build/` if they exist.
3. Clear its settings and cache:

```sh
defaults delete local.usagebar.UsageBar
rm -rf ~/Library/Caches/UsageBar
```

If you set up the Claude status line only for UsageBar, also remove that setting and delete its script and the snapshot at `~/.cache/claude-usage/rate_limits.json`.

## Read the menu

**100%** means the quota window is unused. The bar fills to the remaining percentage. The pace tick marks how much quota would remain if you used it evenly through the window. **Running low** means at most 15% remains or the remaining percentage is below the pace tick. **Almost out** takes precedence at 5% or less.

The top summary shows the lowest remaining percentage overall or for the top agent in the menu. The summary and all icon styles consider only the longest available window for each agent. For example, if an agent has 5-hour and weekly windows, its weekly rows are used. For Agy, the summary and icons use the Gemini quota only. The separate Claude / GPT quota is shown in the rows below. The rows below the summary show remaining percentages and reset times for all windows. Snapshot ages and reset countdowns use the current time. The agent header reports when the first quota row's snapshot age is unknown or more than 10 minutes old. The footer shows the last successful cache update, cache status, and refresh progress or failure.

![Four icon styles in color and monochrome](docs/images/icons.png)

The menu ends with **Refresh**, **Settings** and **Quit UsageBar**. All options are under **Settings**:

- **Display** offers vertical bars, horizontal bars, **Lowest %**, and **Top agent %** for the menu bar icon. Each bar shows the lowest remaining percentage for that agent, in menu order. The percentage styles show the lowest remaining percentage overall or for the agent at the top of the menu. Toggle **Color icon** for color or monochrome.
- **Agents to show**, in the same submenu, has a checkbox for each agent, and the menu stays open while you change them. Only checked agents appear in the menu and icon, and only they are fetched.
- To reorder agents, open the menu, press and hold an agent's panel for 1.2 seconds until a see-through copy of it lifts off and follows the pointer, then drag it up or down. The order is saved when you let go.
- **Show vs. pace**, below **Color icon**, is off by default and available in the two percentage styles. It shows the lowest difference between actual and expected remaining quota, in percentage points. **+12%p** means 12 points ahead of pace, **−8%p** means 8 points behind, and **0%p** means on pace. The icon uses the absolute remaining percentage when none of its longest-window candidates has a pace. The top summary follows the same agent as the icon and always shows its absolute remaining percentage, with its signed pace difference in small type above **left** whenever that window has a pace.
- **Cost analysis** is on by default. Turn it off to hide the amounts and multiples and stop scanning logs for them. Plan badges and quotas stay. Turning it on starts a refresh.
- **Start Claude 5h window after reset** is off by default. While it is on, UsageBar sends one tiny prompt (`hi`, to Haiku at low effort, with thinking, tools and customizations off) whenever Claude's 5-hour window is over, so the next window starts right away. This is the only feature that sends a prompt and uses quota. It also works while the screen is locked or the display is asleep, but not while the Mac is asleep. It needs the live quota read, and it does nothing when the weekly quota is used up or Claude is hidden. A failed attempt is retried after 15 minutes.
- **Refresh interval** has ten notches from half to double (0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.25, 1.5, 1.75 and 2 times). They scale both automatic intervals described below, from 30/150 to 120/600 seconds. The taller notch marks the normal 60/300. The change applies at once.
- **Language** offers **Automatic (System)**, **English**, and **한국어**. Automatic uses Korean if the first preferred system language is Korean (`ko`, `ko-KR`, …) and English otherwise.

**Refresh** (⌘R) requests a refresh immediately. **Quit UsageBar** exits the app.

UsageBar checks for a background refresh at launch and every 10 seconds, or every second while the menu is open. At the normal setting, the refresh interval is 300 seconds from the last fetch attempt, and opening the menu requests a fetch after a 60-second cooldown. Manual refresh bypasses both. Requests made while a refresh is running share that refresh. Background refresh pauses while the display is asleep, the screen saver is active, the screen is locked, or the session is inactive.

### Plan and cost

**Claude [Pro] $138.21 / $3.10 x44.5** means the recorded tokens would cost about $138.21 at standard API rates and $3.10 of the subscription is charged against them. That charge is one week of the plan times the weekly quota used or the time elapsed (pace), whichever is larger. Below pace, idle time counts as cost and lowers the multiple. At or above pace, the multiple shows the value of the quota actually used. Both amounts run from the start of the current weekly quota window through the last refresh. Agy counts Gemini models only, against Gemini's weekly quota. Claude / GPT use in Agy is left out. If the weekly row is missing or the reset is unknown or expired, the amounts cover the last seven days and the multiple is hidden. Hover over the amounts for an explanation or a shortened badge for its full name.

The multiple divides the unrounded API estimate by the unrounded subscription cost and truncates to one decimal. Only the multiple changes colour. Below 1 it is red (0.96 displays as **x0.9**). At or above 1 it is green. A lower bound below 1 stays neutral because the actual value could be higher. The multiple is hidden while weekly quota remaining is at least 98% before rounding, during calculation, or when either amount is unknown or the subscription cost is zero. When figures are too wide for the menu, those of 10,000 or more are shortened (**$1.23M**). Hover over them to see the full figures.

These are estimates from local activity. They exclude other devices, taxes and discounts. Codex requests billed to credits after a quota reaches 100% are left out of the API estimate. **≥** marks a lower bound when a price or some data is unavailable. **–** means unknown, including Max or Ultra without a multiplier. **Calculating…** means the scan will resume on refresh.

UsageBar prorates the monthly USD price over an average month (365.25 / 12 days).

| Agent | Default monthly prices |
| --- | --- |
| Claude | Pro $20 · Max 5x $100 · Max 20x $200 |
| Codex | Plus $20 · Pro 100 (`prolite`) $100 · Pro (`pro`) $200 |
| Agy | Google AI Plus $4.99 · Pro $19.99 · Ultra 5x $99.99 · Ultra 20x $199.99 |

Override any monthly price and refresh. Delete the corresponding key to restore automatic pricing.

```sh
defaults write local.usagebar.UsageBar claudeMonthlyUSD -float 20
defaults write local.usagebar.UsageBar codexMonthlyUSD -float 100
defaults write local.usagebar.UsageBar agyMonthlyUSD -float 19.99
defaults delete local.usagebar.UsageBar agyMonthlyUSD
```

## Data sources

### Claude

UsageBar runs `claude -p /usage` with customizations off and reads its structured report. This is a local command that sends no prompt and uses no tokens, and it covers use in the terminal, the desktop app and other devices. (The optional auto-start setting above is the exception: it sends a prompt.)

If that fails, UsageBar uses the newer of its last good result and the optional snapshot at `~/.cache/claude-usage/rate_limits.json`. The snapshot is only updated by terminal sessions, so it goes stale while you work in the desktop app. A Claude Code `statusLine` command can write the file from the JSON Claude Code provides on stdin. The snapshot has a top-level `captured_at` timestamp and a `rate_limits` object. Either quota window may be omitted. Each included window needs a numeric `used_percentage`. An omitted or null `resets_at` means the reset time is unknown. Timestamps are Unix epoch seconds. Here is a synthetic example. [Claude Code status line reference](https://code.claude.com/docs/en/statusline)

```json
{
  "captured_at": 1893456000,
  "rate_limits": {
    "five_hour": { "used_percentage": 0, "resets_at": 1893474000 },
    "seven_day": { "used_percentage": 0, "resets_at": null }
  }
}
```

On macOS versions with `/usr/bin/jq`, save this example to `~/.claude/usagebar-statusline.sh`. It updates the snapshot only when at least one supported window is present. UsageBar itself does not require `jq`.

```sh
#!/bin/sh
set -eu
dir="$HOME/.cache/claude-usage"
mkdir -p "$dir"
tmp=$(mktemp "$dir/rate_limits.XXXXXX")
trap 'rm -f "$tmp"' EXIT
if /usr/bin/jq -ce '
  (.rate_limits // {} | {five_hour, seven_day} | with_entries(select(.value != null))) as $limits
  | select($limits != {})
  | {captured_at: (now | floor), rate_limits: $limits}
' >"$tmp"; then
  mv -f "$tmp" "$dir/rate_limits.json"
fi
```

Merge this setting into `~/.claude/settings.json`. If you already have a status line, integrate the snapshot writer into your existing command and pass it a copy of the original JSON input so your normal status line still receives it. Send a prompt in Claude Code to populate the quota data, then refresh UsageBar. [Claude Code status line setup](https://code.claude.com/docs/en/statusline)

```json
{
  "statusLine": {
    "type": "command",
    "command": "/bin/sh ~/.claude/usagebar-statusline.sh"
  }
}
```

### Desktop apps only

When an agent has no CLI, UsageBar reads its desktop app instead. It never reads both.

- **ChatGPT**: runs the `codex` bundled in the app, with the same results as the CLI.
- **Antigravity**: starts the app's own server for about two seconds, asks it for the quota and plan, and stops it. The app does not need to be open, but you must be signed in to it. The temporary server keeps its files in UsageBar's cache folder, apart from the app's data.
- **Claude**: runs the Claude Code bundled in the app if it is signed in on its own. Usually it is not, because the app signs it in only for its own sessions. UsageBar then reads the usage history the app saves in `~/Library/Application Support/Claude/plan-usage-history.json`. The app adds to it only when it checks usage itself, such as at launch. The menu therefore shows the age of the figures and no reset times or plan name. The 5h row is hidden once the last entry is over five hours old. For live figures, install the Claude Code CLI and sign in once.

### Codex and Agy

- **Codex** requests `account/rateLimits/read` from `codex app-server`. If the live call produces no usable response or no window rows, it looks for the newest complete `token_count` event with a valid timestamp and a usable quota window in the tails of the five most recently modified `~/.codex/sessions/*/*/*/rollout-*.jsonl` logs.
- **Agy** runs `agy usage` (`agy -p /usage` on versions without it) and parses the tab-separated remaining percentages and optional reset times for the five-hour and weekly windows in **Gemini** and **Claude / GPT**. A malformed percentage shows a usage error for that window. When Agy reports a window as `disabled`, as it does for the five-hour window once the weekly quota is used up, the row shows 0% with that error. An unreadable reset time shows **Reset time unknown** and keeps the percentage.

## Privacy and permissions

UsageBar makes no direct network requests. The CLIs and app components it runs manage their own authentication and network activity. UsageBar talks to the temporary Antigravity server only on this Mac, using a random token it makes for that run. UsageBar requires neither Accessibility nor Screen Recording permission. It runs the Agy CLI without access to Desktop, Documents, Downloads, iCloud Drive and other cloud folders, because Agy looks for skills in places that can link there and macOS would ask you to let UsageBar in.

The collector reads the Claude snapshot or app usage history and estimates usage from local Claude project logs, Codex rollout logs and read-only Agy conversation databases. It gets plan names from `claude auth status --json`, Codex rate limits and Agy's status line. At most once a day, it starts Agy in a private empty folder without sending any keys. The status line command filters account information in memory and writes only the validated plan name to a temporary file. UsageBar never opens credential files or the keychain.

`~/Library/Caches/UsageBar/` holds quota and cost data in `usage.json`, the last Agy plan and check time, the temporary Antigravity server's files, scan progress and refresh locks. The scan cache includes local paths, timestamps, identifiers, hashes, offsets and token counts. It excludes conversation text and account details. Preferences use the `local.usagebar.UsageBar` defaults domain. The optional Claude status line writes its snapshot separately.

## Troubleshooting

| Menu label or symptom | Meaning and what to check |
| --- | --- |
| **Not installed**, or an agent is hidden and its checkbox disabled | UsageBar found neither the CLI on its PATH nor the desktop app. Check where it is installed, then refresh. This status is normally hidden with the agent. |
| **No snapshot** | `claude -p /usage` returned no quota and the snapshot file was missing. Check that the command works in a terminal. If you use a snapshot, check the configured command and send a prompt in Claude Code. |
| **Couldn’t read snapshot** | UsageBar needs a readable UTF-8 JSON file of at most 1 MiB with a numeric `captured_at` and a `rate_limits` object. Check its JSON and compare it with the example. |
| **Sign in to the app first** | The Antigravity app is signed out. Open it and sign in, then refresh. |
| **No data** | Claude had no supported quota windows, the Claude app has not saved any usage yet, or Codex returned no windows from live data or logs. Check CLI configuration and try a session that produces usage data. |
| **Timed out** | The Agy command timed out. Check whether `agy -p /usage` completes in a terminal. A Codex live timeout falls back to logs and may appear as **No data**. |
| **agy error (n)** | Agy exited with an error. The number is its exit status. Run `agy -p /usage` to inspect its output. |
| **Couldn’t parse output** | Agy returned no recognized quota rows. Check that its output includes the expected groups and tab-separated quota fields. |
| **Couldn’t read data** | A source failed during collection. Check that the CLI and its input data are available. |
| **Couldn’t read usage**, **Couldn’t read reset time**, or **Couldn’t read usage window** | A quota, reset timestamp, or window duration had an invalid value. Check for numeric fields in the source data. |
| **Reset time unknown** or **Reset · awaiting update** | The reset timestamp was unavailable, or the cached window has expired. The displayed quota remains at its last collected value until the next successful update. |
| **Loading usage…** | The first successful cache update is pending. |
| **No supported CLI or app installed** | The collector found none of the supported CLIs or apps. |

See the [developer guide](docs/DEVELOPMENT.md) for the cache schema, tests, and previews.

## License

[MIT](LICENSE)
