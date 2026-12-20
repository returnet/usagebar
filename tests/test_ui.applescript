-- Unit tests for UsageBar: osascript tests/test_ui.applescript (needs a build first)
use framework "AppKit"
use scripting additions

property failures : {}
property passes : 0

on check(nm, actual, expected)
	if actual = expected then
		set passes to passes + 1
	else
		set end of failures to nm & ": expected " & (expected as text) & ", got " & (actual as text)
	end if
end check

on run
	set root to do shell script "cd " & quoted form of (POSIX path of ((path to me as text) & "::")) & "/.. && pwd"
	set ui to load script ((root & "/build/UsageBar.app/Contents/Resources/Scripts/main.scpt") as POSIX file)

	my check("background due at 300s", ui's fetchDue(1300, 1000, 300, false), true)
	my check("background not due at 299s", ui's fetchDue(1299, 1000, 300, false), false)
	my check("suppressed never due", ui's fetchDue(99999, 0, 300, true), false)
	my check("first fetch due", ui's fetchDue(1000, 0, 300, false), true)
	my check("open within cooldown", ui's fetchDue(1059, 1000, ui's OPEN_COOLDOWN, false), false)
	my check("open after cooldown", ui's fetchDue(1060, 1000, ui's OPEN_COOLDOWN, false), true)
	my check("intervals", {ui's REFRESH_INTERVAL, ui's OPEN_COOLDOWN}, {300, 60})

	my check("not suppressed initially", ui's isSuppressed(), false)
	ui's displaySlept:(missing value)
	my check("display asleep", ui's isSuppressed(), true)
	ui's displayWoke:(missing value)
	ui's saverStarted:(missing value)
	my check("screensaver", ui's isSuppressed(), true)
	ui's saverStopped:(missing value)
	ui's lockedOn:(missing value)
	my check("locked", ui's isSuppressed(), true)
	ui's lockedOff:(missing value)
	my check("all clear", ui's isSuppressed(), false)
	ui's sessionResigned:(missing value)
	ui's lockedOn:(missing value)
	ui's lockedOff:(missing value)
	my check("screen unlock preserves inactive session", ui's isSuppressed(), true)
	ui's lockedOn:(missing value)
	ui's sessionActivated:(missing value)
	my check("session activation preserves screen lock", ui's isSuppressed(), true)
	ui's lockedOff:(missing value)
	my check("active and unlocked", ui's isSuppressed(), false)

	-- icon helpers: lowest remaining overall and per agent
	set ui's usageRows to {{|agent|:"Claude", |label|:"5h", |remaining|:57, |state|:"ok", |key|:"claude"}, {|agent|:"Claude", |label|:"7d", |remaining|:43, |state|:"ok", |key|:"claude"}, {|agent|:"Codex", |label|:"90m", |remaining|:64, |state|:"warn", |key|:"codex"}, {|agent|:"Agy", |label|:"7d", |remaining|:-1, |state|:"error", |key|:"agy"}, {|agent|:"Agy", |label|:"5h", |remaining|:100, |state|:"ok", |key|:"agy"}}
	my check("lowest overall", ui's lowestIndex(""), 2)
	my check("lowest Codex", ui's lowestIndex("Codex"), 3)
	my check("lowest agy skips error", ui's lowestIndex("Agy"), 5)
	my check("lowest unknown agent", ui's lowestIndex("Nobody"), 0)
	my check("default style", ui's iconStyle() is in {"vbars", "hbars", "lowest", "agent"}, true)

	-- absent agents are hidden
	set split to ui's splitRows({{|agent|:"Claude", |label|:"7d", |remaining|:50, |absent|:false}, {|agent|:"Agy", |remaining|:-1, |absent|:true}, {|agent|:"Codex", |label|:"7d", |remaining|:70}})
	my check("kept rows", count of item 1 of split, 2)
	my check("absent names", item 2 of split, {"Agy"})
	set ui's absentAgents to {"Agy"}
	my check("present agents", ui's presentAgents(), {"Claude", "Codex"})
	set ui's colorOverride to true
	set ui's usageRows to item 1 of split
	my check("two vertical bars", (ui's barsImage("vbars", false))'s |size|()'s width as real, 13.0)
	set ui's absentAgents to {}

	-- The short windows have lower remaining and lower deltas than the weekly windows.
	set wideRows to {{|agent|:"Claude", |label|:"5h", |remaining|:2, |pace|:90, |state|:"crit", |key|:"claude"}, ¬
		{|agent|:"Claude", |label|:"7d", |remaining|:30, |pace|:18, |state|:"ok", |key|:"claude"}, ¬
		{|agent|:"Agy", |sub|:"Gemini", |label|:"7d", |remaining|:90, |pace|:98, |state|:"warn", |key|:"agy"}, ¬
		{|agent|:"Agy", |sub|:"Claude / GPT", |label|:"7d", |remaining|:80, |pace|:75, |state|:"ok", |key|:"agy2"}, ¬
		{|agent|:"Agy", |sub|:"Gemini", |label|:"5h", |remaining|:10, |pace|:100, |state|:"warn", |key|:"agy"}}
	set ui's usageRows to wideRows
	my check("window minutes", {ui's windowMinutes("5h"), ui's windowMinutes("7d"), ui's windowMinutes("x")}, {300, 10080, 0})
	my check("widest Claude is weekly", ui's widestIndex("Claude"), 2)
	my check("widest Agy tie -> lowest", ui's widestIndex("Agy"), 4)
	my check("widest missing agent", ui's widestIndex("Codex"), 0)
	my check("lowest overall ignores shorter windows", ui's lowestIndex(""), 2)
	set ui's usageRows to wideRows & {{|agent|:"Codex", |label|:"90m", |remaining|:20, |pace|:20, |state|:"ok", |key|:"codex"}}
	my check("single short window competes overall", ui's lowestIndex(""), 6)

	set ui's languageOverride to "en"
	set ui's styleOverride to "lowest"
	set ui's agentOverride to "Agy"
	set ui's paceDeltaOverride to false
	set ui's usageRows to wideRows
	my check("lowest absolute title", ((ui's percentTitle("lowest", false))'s |string|()) as text, "● 30%")
	my check("selected absolute title", ((ui's percentTitle("agent", false))'s |string|()) as text, "● 80%")
	my check("tooltip uses absolute remaining with setting off", ui's titleTooltip("agent"), "Claude 30% left · Codex – · Agy 80% left")
	set iconMenu to (ui's iconMenuItem())'s submenu()
	set paceItem to iconMenu's itemAtIndex:6
	my check("pace checkbox after Color icon", {((iconMenu's itemAtIndex:5)'s title()) as text, (paceItem's title()) as text}, {"Color icon", "Show vs. pace"})
	my check("unchecked and enabled in lowest mode", {(paceItem's |state|()) as integer, (paceItem's isEnabled()) as boolean}, {0, true})

	set ui's paceDeltaOverride to true
	my check("delta signs and rounding", {ui's deltaText(11.5), ui's deltaText(-7.5), ui's deltaText(0), ui's deltaText(-0.4)}, {"+12%p", "−8%p", "0%p", "0%p"})
	my check("lowest delta title", ((ui's percentTitle("lowest", false))'s |string|()) as text, "● −8%p")
	set foregroundKey to current application's NSForegroundColorAttributeName
	set behindTitle to ui's percentTitle("lowest", false)
	set dotColor to behindTitle's attribute:foregroundKey atIndex:0 effectiveRange:(missing value)
	set numberColor to behindTitle's attribute:foregroundKey atIndex:2 effectiveRange:(missing value)
	my check("behind pace keeps agent dot hue", (dotColor's isEqual:(ui's toneFor("agy", false))) as boolean, true)
	my check("behind pace uses warning number color", (numberColor's isEqual:(ui's toneFor("warnT", false))) as boolean, true)
	my check("lowest delta tooltip", ui's titleTooltip("lowest"), "Agy 8%p behind pace")
	my check("overall hero stays absolute", ui's heroIndex(), {2, "Tightest limit"})
	set ui's styleOverride to "agent"
	my check("Agy delta picks Gemini weekly", ui's percentSelection("agent", true), {3, -8})
	my check("agent hero stays absolute", ui's heroIndex(), {4, "Selected agent"})
	set ui's agentOverride to "Claude"
	my check("selected delta title", ((ui's percentTitle("agent", false))'s |string|()) as text, "● +12%p")
	my check("selected delta tooltip", ui's titleTooltip("agent"), "Claude 12%p ahead of pace")
	set paceItem to ((ui's iconMenuItem())'s submenu())'s itemAtIndex:6
	my check("checked and enabled in selected mode", {(paceItem's |state|()) as integer, (paceItem's isEnabled()) as boolean}, {1, true})
	repeat with styleName in {"vbars", "hbars"}
		set ui's styleOverride to contents of styleName
		set paceItem to ((ui's iconMenuItem())'s submenu())'s itemAtIndex:6
		my check("checked but disabled in " & styleName, {(paceItem's |state|()) as integer, (paceItem's isEnabled()) as boolean}, {1, false})
		my check("bar tooltip ignores delta in " & styleName, ui's titleTooltip(contents of styleName), ui's barsTooltip())
	end repeat

	set ui's usageRows to {item 1 of wideRows, {|agent|:"Claude", |label|:"7d", |remaining|:30, |pace|:-1, |state|:"ok", |key|:"claude"}}
	my check("selected delta fallback ignores shorter known pace", ((ui's percentTitle("agent", false))'s |string|()) as text, "● 30%")
	my check("overall delta fallback stays absolute", ((ui's percentTitle("lowest", false))'s |string|()) as text, "● 30%")
	my check("fallback tooltip stays absolute", ui's titleTooltip("lowest"), "Claude 30% left")
	set ui's usageRows to (ui's usageRows) & {item 4 of wideRows}
	my check("known pace beats lower absolute with unknown pace", ui's percentSelection("lowest", true), {3, 5})
	set ui's usageRows to {{|agent|:"Claude", |label|:"7d", |remaining|:5, |pace|:12, |state|:"crit", |key|:"claude"}}
	set criticalTitle to ui's percentTitle("lowest", true)
	set numberColor to criticalTitle's attribute:foregroundKey atIndex:2 effectiveRange:(missing value)
	my check("critical delta uses dark critical text color", (numberColor's isEqual:(ui's toneFor("critT", true))) as boolean, true)
	set ui's colorOverride to false
	set monoTitle to ui's percentTitle("lowest", true)
	my check("monochrome delta has no number tint", monoTitle's attribute:foregroundKey atIndex:2 effectiveRange:(missing value), missing value)
	set ui's usageRows to wideRows

	-- colour option
	set ui's colorOverride to false
	my check("mono pref", ui's iconColored(), false)
	my check("mono bars are template", (ui's barsImage("vbars", false))'s isTemplate() as boolean, true)
	set ui's colorOverride to true
	my check("colour bars not template", (ui's barsImage("hbars", true))'s isTemplate() as boolean, false)
	set ui's colorOverride to missing value

	-- Auto considers only the first preferred language. An explicit choice wins.
	my check("auto Korean", ui's languageFor("auto", {"ko-KR", "en-US"}), "ko")
	my check("auto English fallback", ui's languageFor("auto", {"ja-JP", "ko-KR"}), "en")
	my check("auto empty preferences", ui's languageFor("auto", {}), "en")
	my check("override to English", ui's languageFor("en", {"ko"}), "en")
	my check("override to Korean", ui's languageFor("ko", {"en-US"}), "ko")
	my check("Konkani is not Korean", ui's languageFor("auto", {"kok-IN"}), "en")
	my check("bare ko is Korean", ui's languageFor("auto", {"ko"}), "ko")
	set ui's languageOverride to "auto"
	set preferred to (current application's NSLocale's preferredLanguages()) as list
	my check("auto uses system preference", ui's uiLanguage(), ui's languageFor("auto", preferred))
	set langMenu to (ui's languageMenuItem())'s submenu()
	my check("auto checkmark", ((langMenu's itemAtIndex:0)'s |state|()) as integer, 1)

	-- Use a fixed time zone for the wall-clock formats.
	set oldZone to current application's NSTimeZone's defaultTimeZone()
	current application's NSTimeZone's setDefaultTimeZone:(current application's NSTimeZone's timeZoneForSecondsFromGMT:0)
	set ui's updatedEpoch to 1798355400 - 172800
	set shortReset to {|reset|:(ui's updatedEpoch + 3900), |reset_expired|:false}
	set longReset to {|reset|:1798355400, |reset_expired|:false}
	set unknownReset to {|reset|:0, |reset_expired|:false}
	set expiredReset to {|reset|:(ui's updatedEpoch - 1), |reset_expired|:true}
	set cliError to {|error|:"cli_error", |error_detail|:"42"}
	set unreadable to {|error|:"unreadable_snapshot", |error_detail|:""}
	set invalidWindow to {|error|:"read_failed", |error_detail|:"invalid_window"}

	set ui's languageOverride to "en"
	my check("English labels", {ui's windowText("5h"), ui's windowText("7d")}, {"5h", "Weekly"})
	my check("English resets", {ui's resetText(shortReset), ui's resetText(longReset), ui's resetText(unknownReset), ui's resetText(expiredReset)}, {"↻ 1h 05m", "↻ Dec 27, 07:10", "Reset time unknown", "Reset · awaiting update"})
	my check("English age", ui's ageText({|age|:5880}), "1h 38m ago")
	my check("English errors", {ui's errorText(cliError), ui's errorText(unreadable), ui's errorText(invalidWindow)}, {"agy error (42)", "Couldn’t read snapshot", "Couldn’t read usage window"})
	set langItem to ui's languageMenuItem()
	my check("English menu title", (langItem's title()) as text, "Language")
	set englishChoices to (langItem's submenu())'s itemArray() as list
	my check("English language choices", {((item 1 of englishChoices)'s title()) as text, ((item 2 of englishChoices)'s title()) as text, ((item 3 of englishChoices)'s title()) as text}, {"Automatic (System)", "English", "한국어"})
	my check("English checkmark", ((item 2 of englishChoices)'s |state|()) as integer, 1)
	my check("English tooltip", ui's barsTooltip(), "Claude 30% left · Codex – · Agy 80% left")

	set ui's languageOverride to "ko"
	my check("Korean labels", {ui's windowText("5h"), ui's windowText("7d")}, {"5시간", "주간"})
	my check("Korean resets", {ui's resetText(shortReset), ui's resetText(longReset), ui's resetText(unknownReset), ui's resetText(expiredReset)}, {"↻ 1시간 05분", "↻ 12/27 07:10", "리셋 시간 알 수 없음", "리셋됨 · 갱신 대기"})
	my check("Korean age", ui's ageText({|age|:5880}), "1시간 38분 전")
	my check("Korean errors", {ui's errorText(cliError), ui's errorText(unreadable), ui's errorText(invalidWindow)}, {"agy 오류 (42)", "스냅샷을 읽을 수 없음", "사용량 기간을 읽을 수 없음"})
	set langItem to ui's languageMenuItem()
	my check("Korean menu title", (langItem's title()) as text, "언어")
	set koreanChoices to (langItem's submenu())'s itemArray() as list
	my check("Korean language choices", {((item 1 of koreanChoices)'s title()) as text, ((item 2 of koreanChoices)'s title()) as text, ((item 3 of koreanChoices)'s title()) as text}, {"자동 (시스템)", "English", "한국어"})
	my check("Korean checkmark", ((item 3 of koreanChoices)'s |state|()) as integer, 1)
	my check("Korean tooltip", ui's barsTooltip(), "Claude 30% 남음 · Codex – · Agy 80% 남음")
	my check("Korean pace option", (((((ui's iconMenuItem())'s submenu())'s itemAtIndex:6)'s title()) as text), "페이스 대비 표시")
	my check("Korean pace tooltip", ui's titleTooltip("lowest"), "Agy 페이스보다 8%p 초과 사용")
	my check("Korean ahead and on pace", {ui's deltaDescription(12), ui's deltaDescription(0)}, {"페이스보다 12%p 여유", "페이스와 동일"})
	my check("hidden ages", {ui's ageText({|age|:600}), ui's ageText({|age|:-1}), ui's ageText({})}, {"", "", ""})
	my check("old cache reset", ui's resetText({|reset|:(ui's updatedEpoch - 1)}), "리셋됨 · 갱신 대기")
	my check("past reset with stale false flag", ui's resetText({|reset|:(ui's updatedEpoch - 3700), |reset_expired|:false}), "리셋됨 · 갱신 대기")
	my check("negative duration clamps", ui's durationText(-3700), "0분")
	my check("old cache error", ui's errorText({}), "데이터를 읽을 수 없음")
	current application's NSTimeZone's setDefaultTimeZone:oldZone

	if failures is {} then return "OK " & passes & " checks"
	set AppleScript's text item delimiters to linefeed
	error "FAILED " & (count of failures) & linefeed & (failures as text)
end run
