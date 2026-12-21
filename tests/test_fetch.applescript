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

on run argv
	set root to do shell script "cd " & quoted form of (POSIX path of ((path to me as text) & "::")) & "/.. && pwd"
	set f to load script ((root & "/build/UsageBar.app/Contents/Resources/fetch.scpt") as POSIX file)

	if (count of argv) = 2 then
		-- Each child runs the compiled entry point with its own CLI search path.
		set fixtureHome to item 1 of argv
		if f's claudeSnapshotPath() is not fixtureHome & "/.cache/claude-usage/rate_limits.json" then error "collector home was not isolated"
		set f's PATH_PREFIX to "FIXTURE_DIR=" & quoted form of fixtureHome & " WORKER=" & quoted form of (item 2 of argv) & " PATH=" & quoted form of (fixtureHome & "/bin:/usr/bin:/bin") & " "
		return run f
	end if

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
	f's publishRows(fixtureDir, f's takeLock(fixtureDir), {r}, 5880)
	set payload to f's parseJSON(f's readFile(cacheFile))
	my check("cache update epoch", |updated| of payload, 5880)
	set cachedRow to item 1 of |rows| of payload
	my check("cache reset and age", {|reset| of cachedRow, |age| of cachedRow}, {3600, 0})
	my check("cache omits formatted update", f's dictValue(payload, "updated_text") is missing value, true)
	repeat with legacyKey in {"label_ko", "reset_ko", "age_ko", "error_ko"}
		my check("cache omits " & legacyKey, f's dictValue(cachedRow, contents of legacyKey) is missing value, true)
	end repeat
	my check("ISO timestamp with fractional seconds", f's isoToEpoch("2026-12-21T01:02:03.500Z"), 1.7978149235E+9)

	script fixtureFetcher
		property parent : f
		property snapshotPath : ""
		property installed : true
		property failCodex : false
		property codexLiveLimits : missing value
		property hasCodexLogs : true

		on cliExists(nm)
			return installed
		end cliExists

		on claudeSnapshotPath()
			return snapshotPath
		end claudeSnapshotPath

		on codexLive()
			if failCodex then error "fixture failure"
			return codexLiveLimits
		end codexLive

		on codexFromLogs(nowE)
			if not hasCodexLogs then return {}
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

	set fixtureFetcher's codexLiveLimits to {primary:{usedPercent:31, windowDurationMins:"invalid", resetsAt:604800}}
	set fallbackRow to item 1 of (fixtureFetcher's codexRows(100, true))
	my check("Codex error-only live rows fall back to logs", |remaining| of fallbackRow, 83)
	set fixtureFetcher's hasCodexLogs to false
	set liveError to item 1 of (fixtureFetcher's codexRows(100, true))
	my check("Codex keeps live error if logs yield no rows", {|error| of liveError, |error_detail| of liveError}, {"read_failed", "invalid_window"})
	set fixtureFetcher's codexLiveLimits to missing value
	set fixtureFetcher's hasCodexLogs to true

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

	my testCollectorProcesses(f, root)

	if failures is {} then return "OK " & passes & " checks"
	set AppleScript's text item delimiters to linefeed
	error "FAILED " & (count of failures) & linefeed & (failures as text)
end run

on writeFixture(filePath, fixtureText)
	do shell script "printf %s " & quoted form of fixtureText & " > " & quoted form of filePath
end writeFixture

on testCollectorProcesses(f, root)
	set tmpDir to do shell script "mktemp -d"
	set tempHome to tmpDir & "/fixture home"
	set oldPrefix to f's PATH_PREFIX
	set oldTimeout to f's CODEX_TIMEOUT
	script processFetcher
		property parent : f
		property workDir : ""
		on cacheDir()
			return workDir
		end cacheDir
	end script
	set processFetcher's workDir to tempHome
	try
		set binDir to tempHome & "/bin"
		do shell script "mkdir -p " & quoted form of binDir
		set f's PATH_PREFIX to "HOME=" & quoted form of tempHome & " PATH=" & quoted form of (binDir & ":/usr/bin:/bin") & " "
		do shell script "install -m 755 " & quoted form of (root & "/tests/fixtures/codex-server.sh") & " " & quoted form of (binDir & "/codex")
		my testDeadlines(processFetcher, tempHome)
		my testRolloutReads(processFetcher, tempHome)
		my testRollouts(processFetcher, tempHome)
		my testClaudeFiles(processFetcher, tempHome, binDir)
		my testLiveServer(processFetcher, tempHome)
		set f's CODEX_TIMEOUT to 1
		my writeFixture(tempHome & "/mode", "hang")
		set processInfo to current application's NSProcessInfo's processInfo()
		set startedAt to (processInfo's systemUptime()) as real
		set rows to processFetcher's codexRows(1767225660, true)
		set elapsed to ((processInfo's systemUptime()) as real) - startedAt
		my check("live RPC reached the hang fixture", my trimFixture(processFetcher, tempHome & "/hang-started"), "hang")
		my check("live timeout uses real log fallback", |remaining| of item 1 of rows, 83)
		-- The server sleeps for 15 seconds without a deadline.
		my check("live timeout returns before natural exit (" & elapsed & " seconds)", elapsed < 12, true)
		my testAgyCommand(processFetcher, tempHome, binDir)
		my testCollectorEntry(f, root, tmpDir & "/collector home")
	on error errMsg number errNum
		set f's PATH_PREFIX to oldPrefix
		set f's CODEX_TIMEOUT to oldTimeout
		do shell script "rm -rf " & quoted form of tmpDir
		error errMsg number errNum
	end try
	set f's PATH_PREFIX to oldPrefix
	set f's CODEX_TIMEOUT to oldTimeout
	do shell script "rm -rf " & quoted form of tmpDir
end testCollectorProcesses

on testDeadlines(f, tempHome)
	set pidFile to quoted form of (tempHome & "/helper.pid")
	set startedAt to f's nowEpoch()
	set exitCode to 0
	try
		f's runWithDeadline("/bin/sleep 12 & echo $! > " & pidFile & "; exit 0", 1)
	on error number errNum
		set exitCode to errNum
	end try
	my check("open stdout after parent exit times out", exitCode, 143)
	my check("open stdout respects deadline", (f's nowEpoch()) - startedAt < 6, true)
	set helperState to do shell script "helper=$(cat " & pidFile & ") && if kill -0 \"$helper\" 2>/dev/null; then echo alive; else echo gone; fi"
	my check("stdout-holding grandchild is gone", helperState, "gone")
	set exitCode to 0
	try
		f's runWithDeadline("/usr/bin/perl -e 'print q(x) x 1048577'", 5)
	on error number errNum
		set exitCode to errNum
	end try
	my check("oversized output fails", exitCode, 65)
	set exitCode to 0
	try
		f's runWithDeadline("printf failed; exit 42", 5)
	on error number errNum
		set exitCode to errNum
	end try
	my check("child status survives stdout capture", exitCode, 42)
end testDeadlines

on rolloutEvent(ts, eventType, rateLimitsJSON)
	return "{\"type\":\"event_msg\",\"timestamp\":\"" & ts & "\",\"payload\":{\"type\":\"" & eventType & "\",\"rate_limits\":" & rateLimitsJSON & "}}"
end rolloutEvent

on testRollouts(f, tempHome)
	set logDir to tempHome & "/.codex/sessions/2026/01/01"
	do shell script "mkdir -p " & quoted form of logDir
	my check("empty real rollout history", f's codexFromLogs(1767225660), {})
	set earlierLimits to "{\"primary\":{\"used_percent\":90,\"window_minutes\":300}}"
	set goodLimits to "{\"primary\":{\"used_percent\":17,\"window_minutes\":300},\"secondary\":{\"used_percent\":50,\"window_minutes\":0}}"
	set wrongLine to my rolloutEvent("2026-01-01T00:00:49Z", "other", earlierLimits)
	set wrongLine to "{\"note\":\"token_count\"," & text 2 thru -1 of wrongLine
	set recordsByFile to {my rolloutEvent("2026-01-01T00:00:59Z", "token_count", earlierLimits) & linefeed, ¬
		my rolloutEvent("2026-01-01T01:00:29+01:00", "token_count", earlierLimits) & linefeed, ¬
		my rolloutEvent("2026-01-01T00:00:30Z", "token_count", earlierLimits) & linefeed & my rolloutEvent("2026-01-01T00:00:30.9008Z", "token_count", earlierLimits) & linefeed, ¬
		my rolloutEvent("2025-12-31T19:00:30.9009-05:00", "token_count", goodLimits) & linefeed & "{\"payload\":{\"type\":\"token_count\",\"rate_limits\":" & linefeed & my rolloutEvent("2026-01-01T00:00:55Z", "token_count", earlierLimits), ¬
		wrongLine & linefeed & my rolloutEvent("2026-01-01T00:00:58Z", "token_count", "null") & linefeed & my rolloutEvent("2026-01-01T00:00:58Z", "token_count", "{\"primary\":{\"used_percent\":null}}") & linefeed, ¬
		my rolloutEvent("bad-clock", "token_count", earlierLimits) & linefeed & my rolloutEvent("2026-02-31T00:00:00Z", "token_count", earlierLimits) & linefeed & my rolloutEvent("2026-01-01T00:00:59Zjunk", "token_count", earlierLimits) & linefeed}
	repeat with idx from 1 to count of recordsByFile
		set logPath to logDir & "/rollout-" & idx & ".jsonl"
		my writeFixture(logPath, item idx of recordsByFile)
		do shell script "touch -t 20260101000" & idx & " " & quoted form of logPath
	end repeat
	set rows to f's codexFromLogs(1767225660)
	my check("rank complete usable rollout events by epoch", {|remaining| of item 1 of rows, |label| of item 1 of rows, |error_detail| of item 2 of rows}, {83, "5h", "invalid_window"})
	set ageDiff to (|age| of item 1 of rows) - 29.0991
	my check("offset and submillisecond rollout age", ageDiff > -1.0E-6 and ageDiff < 1.0E-6, true)

	-- A syntactically valid event at the cutoff is still part of the preceding line.
	set fragmentText to my rolloutEvent("2026-01-01T00:00:59Z", "token_count", earlierLimits) & linefeed
	set logPath to quoted form of (logDir & "/rollout-cutoff.jsonl")
	set paddingSize to 2000000 - (count characters of fragmentText)
	do shell script "{ printf x%s " & quoted form of fragmentText & "; /usr/bin/perl -e 'print q( ) x $ARGV[0]' " & paddingSize & "; } > " & logPath
	set rows to f's codexFromLogs(1767225660)
	my check("partial first rollout line excluded", |remaining| of item 1 of rows, 83)
	do shell script "{ printf '\\n%s' " & quoted form of fragmentText & "; /usr/bin/perl -e 'print q( ) x $ARGV[0]' " & paddingSize & "; } > " & logPath
	set rows to f's codexFromLogs(1767225660)
	my check("complete line exactly at cutoff included", |remaining| of item 1 of rows, 10)
	do shell script "rm " & logPath

	set tiedTime to "2026-01-01T00:00:45Z"
	set firstEvent to my rolloutEvent(tiedTime, "token_count", earlierLimits) & linefeed
	set laterEvent to my rolloutEvent(tiedTime, "token_count", goodLimits) & linefeed
	set newerPath to logDir & "/rollout-tie-newer.jsonl"
	set olderPath to logDir & "/rollout-tie-older.jsonl"
	my writeFixture(newerPath, firstEvent & laterEvent)
	do shell script "touch -t 202601010009 " & quoted form of newerPath
	set rows to f's codexFromLogs(1767225660)
	my check("same-time rollout events prefer the later record in one file", |remaining| of item 1 of rows, 83)
	my writeFixture(olderPath, firstEvent)
	do shell script "touch -t 202601010008 " & quoted form of olderPath
	set rows to f's codexFromLogs(1767225660)
	my check("same-time rollout events preserve precedence between files", |remaining| of item 1 of rows, 83)
	do shell script "rm " & quoted form of newerPath & " " & quoted form of olderPath
end testRollouts

on testLiveServer(f, tempHome)
	set replyStart to "{\"id\":2,\"result\":{\"rateLimits\":{\"primary\":{\"usedPercent\":31,\"windowDurationMins\":300},\"secondary\":{\"usedPercent\":19,\"windowDurationMins\":"
	set replyEnd to "}}}}"
	set modePath to tempHome & "/mode"
	set replyPath to tempHome & "/reply"
	set closedPath to tempHome & "/closed"
	my writeFixture(replyPath, replyStart & "10080" & replyEnd)
	my writeFixture(modePath, "delayed")
	set lims to f's codexLive()
	set rows to f's codexRowsFromLimits(lims, 0)
	my check("delayed top-level numeric RPC reply", |remaining| of item 1 of rows, 69)
	my check("client closes stdin on reply", my trimFixture(f, closedPath), "delayed")
	repeat with modeName in {"nonzero", "error", "empty", "partial"}
		my writeFixture(modePath, contents of modeName)
		my check("live rejects " & modeName, f's codexLive() is missing value, true)
		if (contents of modeName) is in {"error", "nonzero"} then my check("server reached EOF for " & modeName, my trimFixture(f, closedPath), contents of modeName)
	end repeat
	my writeFixture(modePath, "ok")
	repeat with durationJSON in {"0", "-3", "1.8", "2147483648", "true"}
		my writeFixture(replyPath, replyStart & durationJSON & replyEnd)
		set rows to f's codexRows(1767225660, true)
		my check("live isolates invalid minutes " & durationJSON, {|remaining| of item 1 of rows, |error| of item 2 of rows, |error_detail| of item 2 of rows}, {69, "read_failed", "invalid_window"})
	end repeat
	my writeFixture(replyPath, replyStart & "2147483647" & replyEnd)
	set rows to f's codexRows(1767225660, true)
	my check("largest supported duration", |label| of item 2 of rows, "2147483647m")
	my writeFixture(replyPath, replyStart & "null" & replyEnd)
	set rows to f's codexRows(1767225660, true)
	my check("unknown duration keeps usable quota", {|label| of item 2 of rows, |remaining| of item 2 of rows}, {"?", 81})
end testLiveServer

on trimFixture(f, filePath)
	set fixtureText to f's readFile(filePath)
	if fixtureText is missing value then return ""
	return f's trimText(fixtureText)
end trimFixture

on testAgyCommand(f, tempHome, binDir)
	set agyPath to binDir & "/agy"
	my writeFixture(agyPath, "#!/bin/sh" & linefeed & "[ \"$1 $2\" = '-p /usage' ] && exec /bin/cat \"$HOME/agy.tsv\"" & linefeed)
	do shell script "chmod +x " & quoted form of agyPath
	my writeFixture(tempHome & "/agy.tsv", "Gemini Models" & tab & "Five Hour Limit Remaining" & tab & "oops%" & linefeed & ¬
		"Gemini Models" & tab & "Weekly Limit Remaining" & tab & "4%" & tab & "junk" & linefeed & ¬
		"Claude and GPT models" & tab & "Five Hour Limit Remaining" & linefeed & ¬
		"Claude and GPT models" & tab & "Weekly Limit Remaining" & tab & "82.5%" & tab & "2026-01-01T00:00:00Z" & linefeed)
	set rows to f's agyRows(0)
	my check("agy recognized windows retained", count of rows, 4)
	my check("agy malformed percent identifies window", {|group| of item 1 of rows, |label| of item 1 of rows, |error_detail| of item 1 of rows}, {"agy Gemini", "5h", "invalid_usage"})
	my check("agy malformed reset keeps percent with unknown reset", {|remaining| of item 2 of rows, |reset| of item 2 of rows, |pace| of item 2 of rows}, {4, 0, -1})
	my check("agy missing percent is diagnosed", |error_detail| of item 3 of rows, "invalid_usage")
	my check("agy valid sibling survives", {|remaining| of item 4 of rows, |reset| of item 4 of rows}, {82.5, 1767225600})

	repeat with badDate in {"2026-02-31T00:00:00Z", "2026-12-21T01:02:03Zgarbage", "1500-02-29T00:00:00Z", "2026-12-21T01:02:03+02:60"}
		my writeFixture(tempHome & "/agy.tsv", "Gemini Models" & tab & "Weekly Limit Remaining" & tab & "73%" & tab & badDate)
		set quotaRow to item 1 of (f's agyRows(0))
		my check("invalid agy date keeps quota " & badDate, {|remaining| of quotaRow, |reset| of quotaRow, |reset_expired| of quotaRow}, {73, 0, false})
		my check("ISO parser rejects " & badDate, (f's isoToEpoch(contents of badDate)) is missing value, true)
	end repeat
	my writeFixture(tempHome & "/agy.tsv", "Gemini Models" & tab & "Weekly Limit Remaining" & tab & "73%" & tab & "2024-02-29T01:30:00.125+01:30")
	set quotaRow to item 1 of (f's agyRows(0))
	my check("valid leap day, offset and fraction", |reset| of quotaRow, 1709164800.125)
	my writeFixture(tempHome & "/agy.tsv", "")
	my check("empty agy output", |error| of item 1 of (f's agyRows(0)), "unparsed")
	repeat with statusText in {"42", "127", "143"}
		my writeFixture(agyPath, "#!/bin/sh" & linefeed & "exit " & statusText)
		set quotaRow to item 1 of (f's agyRows(0))
		my check("installed agy exit " & statusText, {|error| of quotaRow, |error_detail| of quotaRow, |absent| of quotaRow}, {"cli_error", contents of statusText, false})
	end repeat
	my writeFixture(agyPath, "#!/bin/sh" & linefeed & "exec /bin/sleep 10")
	set savedTimeout to f's AGY_TIMEOUT
	set f's AGY_TIMEOUT to 1
	my check("agy watchdog timeout", |error| of item 1 of (f's agyRows(0)), "timeout")
	set f's AGY_TIMEOUT to savedTimeout
	do shell script "rm " & quoted form of agyPath
	my check("missing agy is hidden", |absent| of item 1 of (f's agyRows(0)), true)
end testAgyCommand

on testClaudeFiles(f, tempHome, binDir)
	set snapshotFile to tempHome & "/snapshot.json"
	set quotedFile to quoted form of snapshotFile
	do shell script "ln -s /usr/bin/true " & quoted form of (binDir & "/claude")
	set validWindow to "{\"seven_day\":{\"used_percentage\":37}}"
	my check("missing snapshot", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "no_snapshot")
	repeat with badJSON in {"", "{", "[]", "{}", "{\"captured_at\":1,\"rate_limits\":null}", "{\"captured_at\":1,\"rate_limits\":[]}", "{\"captured_at\":1,\"rate_limits\":[{}]}"}
		my writeFixture(snapshotFile, contents of badJSON)
		my check("malformed snapshot " & badJSON, |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "unreadable_snapshot")
	end repeat
	repeat with badCapture in {"\"10\"", "true", "null"}
		my writeFixture(snapshotFile, "{\"captured_at\":" & badCapture & ",\"rate_limits\":" & validWindow & "}")
		my check("wrong capture type " & badCapture, |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "unreadable_snapshot")
	end repeat
	my writeFixture(snapshotFile, "{\"captured_at\":100,\"rate_limits\":{}}")
	my check("valid empty snapshot", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "no_data")
	my writeFixture(snapshotFile, "{\"captured_at\":100,\"rate_limits\":{\"five_hour\":null,\"seven_day\":{\"used_percentage\":37}}}")
	set rows to f's claudeRows(snapshotFile, 100)
	my check("malformed window retains weekly sibling", {|error_detail| of item 1 of rows, |remaining| of item 2 of rows}, {"invalid_usage", 63})
	my writeFixture(snapshotFile, "{\"captured_at\":1797816900,\"rate_limits\":{\"five_hour\":{\"used_percentage\":37,\"resets_at\":1797817000000},\"seven_day\":{\"used_percentage\":25,\"resets_at\":1797903400}}}")
	set {shortRow, weeklyRow} to f's claudeRows(snapshotFile, 1797816900)
	my check("millisecond reset keeps quota with unknown reset and pace", {|remaining| of shortRow, |reset| of shortRow, |reset_expired| of shortRow, |pace| of shortRow}, {63, 0, false, -1})
	my check("millisecond reset preserves the weekly sibling", {|remaining| of weeklyRow, |reset| of weeklyRow}, {75, 1797903400})
	repeat with badCapture in {"-1e12", "101"}
		repeat with badReset in {"-1e12", "1e20", "0"}
			my writeFixture(snapshotFile, "{\"captured_at\":" & badCapture & ",\"rate_limits\":{\"five_hour\":{\"used_percentage\":37,\"resets_at\":" & badReset & "}}}")
			set quotaRow to item 1 of (f's claudeRows(snapshotFile, 100))
			my check("invalid times keep quota " & badCapture & "/" & badReset, {|remaining| of quotaRow, |age| of quotaRow, |reset| of quotaRow, |reset_expired| of quotaRow, |pace| of quotaRow}, {63, -1, 0, false, -1})
		end repeat
	end repeat
	do shell script "chmod 000 " & quotedFile
	my check("unreadable snapshot", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "unreadable_snapshot")
	do shell script "chmod 600 " & quotedFile & " && printf '\\377' > " & quotedFile
	my check("invalid UTF-8 snapshot", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "unreadable_snapshot")
	my writeFixture(snapshotFile, "{\"captured_at\":100,\"rate_limits\":" & validWindow & "}")
	do shell script "/usr/bin/perl -e 'print q( ) x (1048576 - (-s $ARGV[0]))' " & quotedFile & " >> " & quotedFile
	my check("snapshot at size limit", |remaining| of item 1 of (f's claudeRows(snapshotFile, 100)), 63)
	do shell script "printf ' ' >> " & quotedFile
	my check("oversized valid JSON", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "unreadable_snapshot")
	do shell script "rm " & quotedFile & " && mkfifo " & quotedFile
	my check("snapshot FIFO", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "unreadable_snapshot")
end testClaudeFiles

on testRolloutReads(f, tempHome)
	set logDir to tempHome & "/.codex/sessions/2026/01/01"
	set logPath to logDir & "/rollout-private.jsonl"
	do shell script "mkdir -p " & quoted form of logDir
	my writeFixture(logPath, my rolloutEvent("2026-01-01T00:00:30Z", "token_count", "{\"primary\":{\"used_percent\":17,\"window_minutes\":300}}") & linefeed)
	do shell script "chmod 000 " & quoted form of logPath
	my check("unreadable log is diagnosed", |error| of item 1 of (f's codexRows(1767225660, false)), "read_failed")
	set readablePath to logDir & "/rollout-readable.jsonl"
	my writeFixture(readablePath, my rolloutEvent("2026-01-01T00:00:31Z", "token_count", "{\"primary\":{\"used_percent\":17,\"window_minutes\":300}}") & linefeed)
	my check("readable sibling survives a log read failure", |remaining| of item 1 of (f's codexRows(1767225660, false)), 83)
	do shell script "chmod 600 " & quoted form of logPath & " && cd " & quoted form of logDir & " && for n in 1 2 3 4 5; do mkfifo rollout-$n.jsonl; done"
	my check("nonregular rollouts do not displace readable history", |remaining| of item 1 of (f's codexRows(1767225660, false)), 83)
	do shell script "chmod 000 " & quoted form of logDir
	my check("unsearchable log directory", |error| of item 1 of (f's codexRows(1767225660, false)), "read_failed")
	do shell script "chmod 700 " & quoted form of logDir & " && rm -r " & quoted form of logDir
end testRolloutReads

on collectorCommand(root, fixtureHome, workerName)
	return "CFFIXED_USER_HOME=" & quoted form of fixtureHome & " /usr/bin/osascript " & quoted form of (root & "/tests/test_fetch.applescript") & " " & quoted form of fixtureHome & " " & quoted form of workerName
end collectorCommand

on waitForFile(filePath)
	do shell script "i=0; until [ -f " & quoted form of filePath & " ]; do i=$((i+1)); [ $i -lt 400 ] || exit 1; sleep 0.05; done"
end waitForFile

on startPausedCollector(root, fixtureHome)
	set pauseCmd to my collectorCommand(root, fixtureHome, "paused")
	do shell script "cd " & quoted form of fixtureHome & " && { rm -f entered resume status; (" & pauseCmd & " > output 2>&1; echo $? > status.tmp; mv status.tmp status) </dev/null >/dev/null 2>&1 & }"
	my waitForFile(fixtureHome & "/entered")
end startPausedCollector

on resumeCollector(f, fixtureHome)
	do shell script "touch " & quoted form of (fixtureHome & "/resume")
	my waitForFile(fixtureHome & "/status")
	return my trimFixture(f, fixtureHome & "/status")
end resumeCollector

on testCollectorEntry(f, root, fixtureHome)
	set binDir to fixtureHome & "/bin"
	set cdir to fixtureHome & "/Library/Caches/UsageBar"
	set lockPath to quoted form of (cdir & "/fetch.lock")
	set guardPath to quoted form of (cdir & "/fetch.lock.guard")
	set cacheFile to cdir & "/usage.json"
	set nextCmd to my collectorCommand(root, fixtureHome, "next")
	do shell script "mkdir -p " & quoted form of binDir
	my writeFixture(binDir & "/agy", "#!/bin/sh
set -e
if [ \"$WORKER\" = paused ]; then
	touch \"$FIXTURE_DIR/entered\"
	i=0
	until [ -f \"$FIXTURE_DIR/resume\" ]; do i=$((i+1)); [ $i -lt 600 ] || exit 1; sleep 0.05; done
	pct=11
else
	pct=82
fi
printf 'Gemini Models\\tWeekly Limit Remaining\\t%s%%\\n' \"$pct\"")
	do shell script "chmod +x " & quoted form of (binDir & "/agy")
	-- A real collector pauses in its CLI. A second request first sees contention,
	-- then recovers the aged lock and publishes a different quota before A resumes.
	my startPausedCollector(root, fixtureHome)
	my check("live collector is busy", do shell script nextCmd, "busy")
	do shell script "touch -t 200001010000 " & lockPath
	my check("successor publishes", do shell script nextCmd, "ok")
	set newBytes to f's readFile(cacheFile)
	set payload to f's parseJSON(newBytes)
	my check("successor quota", |remaining| of last item of |rows| of payload, 82)
	my check("old collector completes", my resumeCollector(f, fixtureHome), "0")
	my check("old owner skipped", my trimFixture(f, fixtureHome & "/output"), "superseded")
	my check("old collector preserves successor bytes", f's readFile(cacheFile), newBytes)

	-- An immutable destination rejects rename even when its parent is writable.
	do shell script "chflags uchg " & quoted form of cacheFile
	set publishStatus to 0
	try
		do shell script nextCmd
	on error number errNum
		set publishStatus to errNum
	end try
	do shell script "chflags nouchg " & quoted form of cacheFile
	my check("write failure exits nonzero", publishStatus is not 0, true)
	my check("failed publish preserves previous cache", f's readFile(cacheFile), newBytes)
	my check("retry after write failure", do shell script nextCmd, "ok")

	f's takeLock(cdir)
	do shell script "/usr/bin/perl -e 'utime time, time + 3600, $ARGV[0] or die $!' " & lockPath
	my check("future lock recovered", do shell script nextCmd, "ok")

	-- lockf's own EX_TEMPFAIL is also contention. An unusable guard is an error.
	set holdGuard to "set -e; cd \"$1\"; touch guard-held; i=0; until [ -f drop-guard ]; do i=$((i+1)); [ $i -lt 300 ] || exit 1; sleep 0.05; done"
	do shell script "/usr/bin/lockf -kw " & guardPath & " /bin/sh -c " & quoted form of holdGuard & " sh " & quoted form of fixtureHome & " </dev/null >/dev/null 2>&1 &"
	my waitForFile(fixtureHome & "/guard-held")
	my check("held OS guard is busy", do shell script nextCmd, "busy")
	do shell script "touch " & quoted form of (fixtureHome & "/drop-guard")
	do shell script "chmod 000 " & guardPath
	set guardStatus to 0
	try
		do shell script nextCmd
	on error number errNum
		set guardStatus to errNum
	end try
	my check("unusable guard makes collector fail", guardStatus is not 0, true)
	do shell script "chmod 600 " & guardPath
	set currentOwner to f's takeLock(cdir)
	do shell script "rm " & quoted form of (cdir & "/fetch.lock/owner")
	set releaseStatus to 0
	try
		f's releaseLock(cdir, currentOwner)
	on error number errNum
		set releaseStatus to errNum
	end try
	my check("missing owner makes release fail", releaseStatus is not 0, true)

	set blockedHome to fixtureHome & "/blocked"
	do shell script "mkdir " & quoted form of blockedHome & " && touch " & quoted form of (blockedHome & "/Library")
	set dirFailure to ""
	try
		do shell script my collectorCommand(root, blockedHome, "next")
	on error errMsg
		set dirFailure to errMsg
	end try
	my check("cache directory creation error reaches caller", dirFailure contains "could not create cache directory", true)
end testCollectorEntry
