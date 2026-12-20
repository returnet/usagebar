-- Unit tests for UsageFetch: osascript tests/test_fetch.applescript (needs a build first)
use framework "Foundation"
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
	set f to load script ((root & "/build/UsageBar.app/Contents/Resources/fetch.scpt") as POSIX file)

	-- agy parsing: remaining -> used, ordering, reset parsing, no-reset rows
	set agyText to "Gemini Models" & tab & "Weekly Limit Remaining" & tab & "100%" & tab & "2026-12-27T05:52:01Z" & linefeed & ¬
		"Gemini Models" & tab & "Five Hour Limit Remaining" & tab & "75%" & tab & "2026-12-20T19:24:55Z" & linefeed & ¬
		"Claude and GPT models" & tab & "Weekly Limit Remaining" & tab & "40%" & tab & linefeed & ¬
		"Claude and GPT models" & tab & "Five Hour Limit Remaining" & tab & "100%"
	set rows to f's parseAgy(agyText, 0)
	my check("agy count", count of rows, 4)
	my check("agy 1 sub", |sub| of item 1 of rows, "Gemini")
	my check("agy agent name", |agent| of item 1 of rows, "Agy")
	my check("agy error agent name", |agent| of (f's errorRow("agy", "timeout", "")), "Agy")
	my check("agy 1 label", |label| of item 1 of rows, "5h")
	my check("agy 1 remaining", |remaining| of item 1 of rows, 75.0)
	my check("agy 4 key", |key| of item 4 of rows, "agy2")
	my check("agy 4 remaining", |remaining| of item 4 of rows, 40.0)
	my check("agy 4 pace", |pace| of item 4 of rows, -1)
	my check("agy 4 unknown reset", {|reset| of item 4 of rows, |reset_expired| of item 4 of rows}, {0, false})
	my check("agy garbage", count of (f's parseAgy("error: not logged in", 0)), 0)

	-- pace + states
	set r to f's makeRow("Claude", "5h", 25, 3600, 0, 0)
	my check("pace", |pace| of r, 20.0)
	my check("state ok", |state| of r, "ok")
	my check("label", |label| of r, "5h")
	my check("reset epoch", |reset| of r, 3600)
	my check("fresh age is retained", |age| of r, 0)
	my check("unknown age", |age| of (f's makeRow("Codex", "7d", 1, 999999, missing value, 5880)), -1)
	my check("behind pace", |state| of (f's makeRow("Codex", "7d", 90, 302400, 0, 0)), "warn")
	my check("floor warn", |state| of (f's makeRow("Claude", "7d", 86, 3600, 0, 0)), "warn")
	my check("crit", |state| of (f's makeRow("Claude", "7d", 97, 1000, 0, 0)), "crit")
	my check("stale age", |age| of (f's makeRow("Codex", "7d", 1, 999999, 0, 5880)), 5880)
	my check("error code", |error| of (f's errorRow("agy", "timeout", "")), "timeout")
	my check("CLI error detail", |error_detail| of (f's errorRow("agy", "cli_error", "42")), "42")
	my check("error row not absent", |absent| of (f's errorRow("agy", "timeout", "")), false)
	my check("absent row", |absent| of (f's absentRow("Codex")), true)
	my check("absent row error", |error| of (f's absentRow("Codex")), "not_installed")
	my check("absent row agent", |agent| of (f's absentRow("agy")), "Agy")
	my check("data row not absent", |absent| of (f's makeRow("Claude", "5h", 1, 100, 0, 0)), false)
	my check("cli missing", f's cliExists("definitely-not-a-real-cli-xyz"), false)
	my check("cli present", f's cliExists("osascript"), true)
	set expiredRow to f's makeRow("Codex", "60m", 99, 99, 0, 100)
	my check("expired window", {|remaining| of expiredRow, |pace| of expiredRow, |state| of expiredRow, |reset_expired| of expiredRow}, {100, -1, "ok", true})
	my check("60m pace", f's paceRemaining("60m", 1800, 0), 50)
	my check("2d pace", f's paceRemaining("2d", 43200, 0), 25)
	my check("numeric string quota rejected", |state| of (f's makeRow("Codex", "5h", "25", 100, 0, 0)), "error")
	my check("null quota rejected", |state| of (f's makeRow("Codex", "5h", missing value, 100, 0, 0)), "error")

	-- Codex live payload
	set lims to {primary:{usedPercent:31, windowDurationMins:10080, resetsAt:604800}, secondary:{usedPercent:12, windowDurationMins:300, resetsAt:100}}
	set cr to f's codexRowsFromLimits(lims, 0)
	my check("codex count", count of cr, 2)
	my check("codex order", |label| of item 1 of cr, "5h")
	my check("codex remaining", |remaining| of item 2 of cr, 69.0)

	-- Fixtures use a temporary cache and stub the CLI availability and other sources.
	set fixtureDir to do shell script "mktemp -d"
	set tmp to fixtureDir & "/snapshot.json"
	set cacheFile to fixtureDir & "/usage.json"
	f's writeJSON(cacheFile, {r}, 5880)
	set payload to f's parseJSON(f's readFile(cacheFile))
	my check("cache update epoch", |updated| of payload, 5880)
	set cachedRow to item 1 of |rows| of payload
	my check("cache reset and age", {|reset| of cachedRow, |age| of cachedRow}, {3600, 0})
	my check("cache omits formatted update", f's dictValue(payload, "updated_text") is missing value, true)
	repeat with legacyKey in {"label_ko", "reset_ko", "age_ko", "error_ko"}
		my check("cache omits " & legacyKey, f's dictValue(cachedRow, contents of legacyKey) is missing value, true)
	end repeat
	script fixtureFetcher
		property parent : f
		property snapshotPath : ""
		property installed : true
		property failCodex : false

		on cliExists(nm)
			return installed
		end cliExists

		on claudeSnapshotPath()
			return snapshotPath
		end claudeSnapshotPath

		on codexLive()
			if failCodex then error "fixture failure"
			return missing value
		end codexLive

		on codexFromLogs(nowE)
			return {my makeRow("Codex", "5h", 17, 1000, nowE, nowE)}
		end codexFromLogs

		on agyRows(nowE)
			return my parseAgy("Gemini Models" & tab & "Five Hour Limit Remaining" & tab & "75%", nowE)
		end agyRows
	end script
	set fixtureFetcher's snapshotPath to tmp

	-- Lock ownership survives stale recovery and a late release by the former owner.
	set firstOwner to f's takeLock(fixtureDir)
	my check("first lock acquired", firstOwner is not missing value, true)
	f's releaseLock(fixtureDir, "unrelated owner")
	my check("non-owner leaves lock held", f's takeLock(fixtureDir) is missing value, true)
	do shell script "touch -t 200001010000 " & quoted form of (fixtureDir & "/fetch.lock")
	set nextOwner to f's takeLock(fixtureDir)
	my check("stale lock recovered with new owner", nextOwner is not missing value and nextOwner is not firstOwner, true)
	f's releaseLock(fixtureDir, firstOwner)
	my check("former owner leaves replacement held", f's takeLock(fixtureDir) is missing value, true)
	f's releaseLock(fixtureDir, nextOwner)
	set finalOwner to f's takeLock(fixtureDir)
	my check("owner can release lock", finalOwner is not missing value, true)
	f's releaseLock(fixtureDir, finalOwner)

	do shell script "printf '%s' " & quoted form of "{\"captured_at\":100,\"rate_limits\":{\"five_hour\":{\"used_percentage\":25,\"resets_at\":1000},\"seven_day\":{\"used_percentage\":55,\"resets_at\":9000}}}" & " > " & quoted form of tmp
	set cl to fixtureFetcher's claudeRows(tmp, 100)
	my check("claude count", count of cl, 2)
	my check("claude 7d remaining", |remaining| of item 2 of cl, 45.0)
	my check("claude missing", |error| of item 1 of (fixtureFetcher's claudeRows(fixtureDir & "/missing.json", 0)), "no_snapshot")

	set fixtureFetcher's installed to false
	my check("Claude absent despite snapshot", |absent| of item 1 of (fixtureFetcher's claudeRows(tmp, 100)), true)
	my check("Codex absent despite logs", |absent| of item 1 of (fixtureFetcher's codexRows(100, false)), true)
	set fixtureFetcher's installed to true

	do shell script "printf '%s' " & quoted form of "{\"captured_at\":100,\"rate_limits\":{\"five_hour\":{\"used_percentage\":true,\"resets_at\":1000},\"seven_day\":{\"used_percentage\":55,\"resets_at\":9000}}}" & " > " & quoted form of tmp
	set collected to fixtureFetcher's collectRows(100)
	my check("boolean Claude quota errors", {|agent| of item 1 of collected, |state| of item 1 of collected}, {"Claude", "error"})
	my check("sibling and other sources keep their quota", {|remaining| of item 2 of collected, |remaining| of item 3 of collected, |remaining| of item 4 of collected}, {45, 83, 75})
	set fixtureFetcher's failCodex to true
	set collected to fixtureFetcher's collectRows(100)
	my check("source exception stays with Codex", {|agent| of item 3 of collected, |state| of item 3 of collected, |remaining| of item 4 of collected}, {"Codex", "error", 75})
	do shell script "rm -rf " & quoted form of fixtureDir

	my check("deadline preserves command output", f's runWithDeadline("printf ok", 5), "ok")
	set deadlineStatus to 0
	set deadlineStart to f's nowEpoch()
	try
		f's runWithDeadline("trap '' TERM; /bin/sleep 15 | /bin/cat", 1)
	on error number errNum
		set deadlineStatus to errNum
	end try
	my check("TERM-resistant command times out", deadlineStatus, 143)
	my check("TERM-resistant pipeline ends before natural exit", (f's nowEpoch()) - deadlineStart < 12, true)

	if failures is {} then return "OK " & passes & " checks"
	set AppleScript's text item delimiters to linefeed
	error "FAILED " & (count of failures) & linefeed & (failures as text)
end run
