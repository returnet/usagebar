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

-- With no CLI on PATH, each agent is read through its desktop app.
on testAppSources(f, fixtureDir)
	set appRoot to fixtureDir & "/apps"
	set appData to appRoot & "/data"
	script appFetcher
		property parent : f
		property cliNames : {}
		on cliExists(nm)
			return nm is in cliNames
		end cliExists
		on cacheDir()
			return appRoot
		end cacheDir
		on claudeAppData()
			return appData
		end claudeAppData
		on claudeSnapshotPath()
			return appRoot & "/snapshot.json"
		end claudeSnapshotPath
	end script
	set f's APP_FOLDERS to {appRoot & "/none", appRoot}
	do shell script "mkdir -p " & quoted form of appData
	my check("no CLI or app", {appFetcher's cliCommand("claude"), appFetcher's cliCommand("codex"), appFetcher's cliCommand("agy")}, {"", "", ""})
	my check("no Agy app is hidden", |absent| of item 1 of (appFetcher's agyRows(0)), true)
	my check("no Claude app is hidden", |absent| of item 1 of (appFetcher's claudeStoredRows(1000)), true)

	-- Claude's bundled CLI: newest version, either folder layout, then a pause after a failure.
	set bundled to "/claude.app/Contents/MacOS/claude"
	do shell script "cd " & quoted form of appData & " && mkdir -p claude-code/1.0" & (text 1 thru -8 of bundled) & " claude-code/2.0/build" & (text 1 thru -8 of bundled) & " && printf '#!/bin/sh\necho run >> \"$0.runs\"\n' > claude-code/1.0" & bundled & " && cp claude-code/1.0" & bundled & " claude-code/2.0/build" & bundled & " && chmod +x claude-code/1.0" & bundled & " claude-code/2.0/build" & bundled & " && touch -t 202001010000 claude-code/1.0 && : > claude-code/note"
	my check("newest bundled Claude", appFetcher's appBinary("claude") ends with "/claude-code/2.0/build" & bundled, true)
	set nowE to f's nowEpoch()
	my check("signed-out bundled Claude", appFetcher's claudeLiveRows(nowE), {})
	my check("bundled Claude pauses after a failure", appFetcher's claudeLiveRows(nowE), {})
	my check("bundled Claude ran once", do shell script "wc -l < " & quoted form of (appData & "/claude-code/2.0/build" & bundled & ".runs") & " | tr -d ' '", "1")
	my check("bundled Claude resumes", appFetcher's claudeCommand(nowE + 1000) is not "", true)
	set appFetcher's cliNames to {"claude"}
	my check("CLI wins over the app", appFetcher's claudeCommand(nowE), "claude")
	set appFetcher's cliNames to {}

	-- Claude's own usage history
	set historyFile to appData & "/plan-usage-history.json"
	do shell script "printf %s '{\"version\":2,\"samples\":[{\"t\":500000,\"org\":\"a\",\"u\":{\"fh\":90,\"sd\":91}},{\"t\":1000000,\"org\":\"a\",\"u\":{\"fh\":12,\"sd\":34}}]}' > " & quoted form of historyFile
	set rows to appFetcher's claudeStoredRows(1060)
	my check("history windows", {|label| of item 1 of rows, |label| of item 2 of rows}, {"5h", "7d"})
	my check("history newest sample", {|remaining| of item 1 of rows, |remaining| of item 2 of rows}, {88, 66})
	my check("history age and unknown reset", {|age| of item 1 of rows, |reset| of item 1 of rows}, {60, 0})
	set rows to appFetcher's claudeStoredRows(1000 + 18000)
	my check("history drops an ended 5h window", {count of rows, |label| of item 1 of rows}, {1, "7d"})
	my check("history expires after a week", |absent| of item 1 of (appFetcher's claudeStoredRows(1000 + 604800)), true)
	my check("history from the future", appFetcher's claudeAppRows(historyFile, 900), {})
	set appFetcher's cliNames to {"claude"}
	do shell script "printf %s '{\"captured_at\":2000,\"rate_limits\":{\"five_hour\":{\"used_percentage\":50}}}' > " & quoted form of (appRoot & "/snapshot.json")
	my check("newer snapshot wins", |remaining| of item 1 of (appFetcher's claudeStoredRows(4000)), 50)
	do shell script "printf %s '{\"captured_at\":900,\"rate_limits\":{\"five_hour\":{\"used_percentage\":50}}}' > " & quoted form of (appRoot & "/snapshot.json")
	my check("newer history wins", |remaining| of item 1 of (appFetcher's claudeStoredRows(4000)), 88)
	my check("recent snapshot needs no history", |remaining| of item 1 of (appFetcher's claudeStoredRows(1100)), 50)
	set appFetcher's cliNames to {}
	do shell script "printf '{\"samples\":[]}' > " & quoted form of historyFile & " && mkdir -p " & quoted form of (appRoot & "/Claude.app/Contents/MacOS") & " && cp /usr/bin/true " & quoted form of (appRoot & "/Claude.app/Contents/MacOS/Claude")
	my check("Claude app without history", |error| of item 1 of (appFetcher's claudeStoredRows(1100)), "no_data")

	-- ChatGPT's bundled Codex
	set codexFolder to appRoot & "/ChatGPT.app/Contents/Resources/codex-cli/bin"
	set codexReply to "#!/bin/sh
echo '{\"id\":2,\"result\":{\"rateLimits\":{\"primary\":{\"usedPercent\":40,\"windowDurationMins\":300,\"resetsAt\":9000}}}}'"
	do shell script "mkdir -p " & quoted form of codexFolder & " && printf %s " & quoted form of codexReply & " > " & quoted form of (codexFolder & "/codex") & " && chmod +x " & quoted form of (codexFolder & "/codex")
	my check("bundled Codex quota", |remaining| of item 1 of (appFetcher's codexRows(1000, true)), 60)

	-- Antigravity's server: a stand-in that checks the token and answers both requests.
	set serverFolder to appRoot & "/Antigravity.app/Contents/Resources/bin"
	set fakeServer to "#!/usr/bin/perl
use IO::Socket::INET;
$| = 1;
my ($dir) = map { /^--gemini_dir=(.*)/ } @ARGV;
my $mode = -e \"$dir/../agy-mode\" ? do { local (@ARGV, $/) = \"$dir/../agy-mode\"; <> } : '';
exit 3 if $mode eq 'crash';
my $s = IO::Socket::INET->new(Listen=>5, LocalAddr=>'127.0.0.1') or die;
print STDERR 'Language server listening on random port at ', $s->sockport, \" for HTTP\\n\";
open my $pidfile, '>', \"$dir/../agy-pid\"; print $pidfile $$; close $pidfile;
while (my $c = $s->accept) {
    my $head = ''; while (my $l = <$c>) { last if $l =~ /^\\r?$/; $head .= $l }
    read $c, my $body, 2;
    my ($token) = $head =~ /x-codeium-csrf-token: (\\S+)/i;
    my ($code, $json) = (200, '{\"userStatus\":{\"email\":\"x\",\"userTier\":{\"name\":\"Google AI Pro\"}}}');
    $json = '{\"response\":{\"groups\":[{\"buckets\":[{\"bucketId\":\"gemini-weekly\",\"remainingFraction\":0.25,\"resetTime\":\"2026-12-27T05:52:01Z\"},{\"bucketId\":\"gemini-5h\",\"resetTime\":\"2026-12-26T02:56:13Z\"},{\"bucketId\":\"other-5h\",\"remainingFraction\":1}]},{\"buckets\":[{\"bucketId\":\"3p-weekly\"},{\"bucketId\":\"3p-5h\",\"remainingFraction\":1}]}]}}' if $head =~ /RetrieveUserQuotaSummary/;
    ($code, $json) = (500, '{\"message\":\"You are not logged into Antigravity.\"}') if $mode eq 'out';
    ($code, $json) = (403, '{}') unless $token && $token eq $ENV{ANTIGRAVITY_SERVER_CSRF_TOKEN};
    print $c \"HTTP/1.1 $code x\\r\\nContent-Length: \", length $json, \"\\r\\nConnection: close\\r\\n\\r\\n$json\";
    close $c;
}"
	do shell script "mkdir -p " & quoted form of serverFolder & " && printf %s " & quoted form of fakeServer & " > " & quoted form of (serverFolder & "/language_server") & " && chmod +x " & quoted form of (serverFolder & "/language_server")
	set rows to appFetcher's agyRows(1.7982E+9)
	my check("Agy app rows", count of rows, 3)
	my check("Agy app plan", |plan| of item 1 of rows, "Google AI Pro")
	my check("Agy app spent window", {|label| of item 1 of rows, |remaining| of item 1 of rows}, {"5h", 0})
	my check("Agy app weekly", {|key| of item 2 of rows, |remaining| of item 2 of rows}, {"agy", 25})
	my check("Agy app other group", {|key| of item 3 of rows, |label| of item 3 of rows, |remaining| of item 3 of rows}, {"agy2", "5h", 100})
	my check("Agy server is stopped", do shell script "kill -0 $(cat " & quoted form of (appRoot & "/agy-pid") & ") 2>/dev/null && echo running || echo stopped", "stopped")
	my check("Agy server log is not kept", do shell script "ls " & quoted form of (appRoot & "/antigravity"), "")
	do shell script "printf out > " & quoted form of (appRoot & "/agy-mode")
	my check("Agy app signed out", |error| of item 1 of (appFetcher's agyRows(0)), "signed_out")
	do shell script "printf crash > " & quoted form of (appRoot & "/agy-mode")
	my check("Agy app server failure", |error| of item 1 of (appFetcher's agyRows(0)), "read_failed")
	set f's APP_FOLDERS to {}
end testAppSources

on testAutoStart(f, tmpDir)
	set weekly to {|agent|:"Claude", |label|:"7d", |error|:"", |reset|:90000, |remaining|:50, |age|:0}
	set busyRow to {|agent|:"Claude", |label|:"5h", |error|:"", |reset|:5000, |remaining|:80, |age|:0}
	set ended to {|agent|:"Claude", |label|:"5h", |error|:"", |reset|:900, |remaining|:100, |age|:0}
	set spent to {|agent|:"Claude", |label|:"7d", |error|:"", |reset|:90000, |remaining|:0, |age|:0}
	set oldRow to {|agent|:"Claude", |label|:"7d", |error|:"", |reset|:90000, |remaining|:50, |age|:600}
	my check("auto-start only for a live, idle 5h window with weekly quota", {f's autoStartDue({busyRow, weekly}, 1000), f's autoStartDue({ended, weekly}, 1000), f's autoStartDue({weekly}, 1000), f's autoStartDue({spent}, 1000), f's autoStartDue({oldRow}, 1000), f's autoStartDue({}, 1000)}, {false, true, true, false, false, false})

	set dirPath to tmpDir & "/auto start"
	do shell script "mkdir -p " & quoted form of dirPath
	script starter
		property parent : f
		property enabled : false
		property sent : 0
		on autoStartOn()
			return enabled
		end autoStartOn
		on claudeCommand(nowE)
			return "claude"
		end claudeCommand
		on claudeStartCommand(claudeCmd)
			return "true"
		end claudeStartCommand
		on runWithDeadline(cmd, timeoutSec)
			set sent to sent + 1
			return ""
		end runWithDeadline
		on claudeLiveRows(nowE)
			return {}
		end claudeLiveRows
	end script
	starter's autoStartClaude({weekly}, dirPath, 1000)
	my check("auto-start is off by default", starter's sent, 0)
	set starter's enabled to true
	starter's autoStartClaude({weekly}, dirPath, 1000)
	starter's autoStartClaude({weekly}, dirPath, 1100)
	my check("auto-start does not repeat at once", starter's sent, 1)
	starter's autoStartClaude({weekly}, dirPath, 1900)
	my check("auto-start retries later", starter's sent, 2)
end testAutoStart

on run argv
	set root to do shell script "cd " & quoted form of (POSIX path of ((path to me as text) & "::")) & "/.. && pwd"
	set f to load script ((root & "/build/UsageBar.app/Contents/Resources/fetch.scpt") as POSIX file)

	set f's APP_FOLDERS to {} -- never the real desktop apps
	set f's hiddenOverride to {} -- nor the user's choice of agents

	if (count of argv) = 2 then
		if item 2 of argv is "probe-interrupt" then
			set f's PATH_PREFIX to "INTERRUPT=1 PATH=" & quoted form of ((item 1 of argv) & "/probe:/bin:/usr/bin") & " "
			return f's probeAgy(item 1 of argv)
		end if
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

		on claudeLiveRows(nowE)
			return {} -- never the real CLI
		end claudeLiveRows

		on claudeSnapshotPath()
			return snapshotPath
		end claudeSnapshotPath

		on claudeAppData()
			return snapshotPath & ".app"
		end claudeAppData

		on startReads(hiddenNames, nowE)
			-- never the real CLIs
		end startReads

		on codexLive(codexCmd)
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

	my testAppSources(f, fixtureDir)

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
	repeat with expected in {{{"Claude"}, {"Codex", "Agy"}}, {{"Codex", "Agy"}, {"Claude"}}, {{"Claude", "Codex", "Agy"}, {}}}
		set {hiddenNames, readNames} to contents of expected
		set f's hiddenOverride to hiddenNames
		set seenNames to {}
		repeat with r in fixtureFetcher's collectRows(100)
			if |agent| of r is not in seenNames then set end of seenNames to |agent| of r
		end repeat
		my check("agents switched off are not read", seenNames, readNames)
	end repeat
	set f's hiddenOverride to {}
	set collected to fixtureFetcher's collectRows(100)
	my check("boolean Claude quota errors", {|agent| of item 1 of collected, |state| of item 1 of collected}, {"Claude", "error"})
	my check("sibling and other sources keep their quota", {|remaining| of item 2 of collected, |remaining| of item 3 of collected, |remaining| of item 4 of collected}, {45, 83, 75})
	set fixtureFetcher's failCodex to true
	set collected to fixtureFetcher's collectRows(100)
	my check("source exception stays with Codex", {|agent| of item 3 of collected, |state| of item 3 of collected, |remaining| of item 4 of collected}, {"Codex", "error", 75})
	my testAccounting(f, fixtureDir, root)
	do shell script "rm -rf " & quoted form of fixtureDir

	set startedAt to f's nowEpoch()
	repeat with tagText in {"one", "two", "three"}
		f's startRead("/bin/sleep 1; echo " & tagText, 5, "")
	end repeat
	set outputs to {}
	repeat with tagText in {"three", "one", "two"}
		set end of outputs to f's runWithDeadline("/bin/sleep 1; echo " & tagText, 5)
	end repeat
	my check("reads started ahead run at once and keep their own output", {outputs, (f's nowEpoch()) - startedAt < 2.5}, {{"three", "one", "two"}, true})
	f's startRead("exit 7", 5, "")
	my check("a read started ahead keeps its status", my deadlineExit(f, "exit 7", 5), 7)
	set boxedCat to "/usr/bin/sandbox-exec -p " & quoted form of f's agySandbox() & " /bin/ls "
	my check("agy cannot read personal folders", my deadlineExit(f, boxedCat & "\"$HOME/Documents\"", 5) is 0, false)
	my check("agy can read its own folders", my deadlineExit(f, boxedCat & "\"$HOME/Library/Caches\"", 5) is 0, true)
	set agyWindow to "Claude and GPT models" & tab & "Five Hour Limit Remaining" & tab
	set offRow to item 1 of f's parseAgy(agyWindow & "disabled", 0)
	set oddRow to item 1 of f's parseAgy(agyWindow & "soon", 0)
	my check("a window that Agy switched off differs from unreadable usage", {|state| of offRow, |error_detail| of offRow, |state| of oddRow, |error_detail| of oddRow}, {"error", "quota_disabled", "error", "invalid_usage"})
	set agyCmd to f's agyUsageCommand()
	repeat with agyCase in {{"  usage   Show account quota usage", "usage"}, {"  update  Update CLI", "-p /usage"}}
		set fakeAgy to "agy() { if [ \"$1\" = --help ]; then echo '" & item 1 of agyCase & "'; else echo \"$@\"; fi; }; box() { shift 2; \"$@\"; }; "
		set plainCmd to ((current application's NSString's stringWithString:agyCmd)'s stringByReplacingOccurrencesOfString:"/usr/bin/sandbox-exec" withString:"box") as text
		my check("agy command for a CLI listing " & item 1 of agyCase, f's runWithDeadline(fakeAgy & plainCmd, 5), item 2 of agyCase)
	end repeat
	my check("deadline preserves command output", f's runWithDeadline("printf ok", 5), "ok")
	set deadlineStart to f's nowEpoch()
	set deadlineStatus to my deadlineExit(f, "trap '' TERM; /bin/sleep 15 | /bin/cat", 1)
	my check("TERM-resistant command times out", deadlineStatus, 143)
	my check("TERM-resistant pipeline ends before natural exit", (f's nowEpoch()) - deadlineStart < 12, true)

	my testCollectorProcesses(f, root)

	if failures is {} then return "OK " & passes & " checks"
	set AppleScript's text item delimiters to linefeed
	error "FAILED " & (count of failures) & linefeed & (failures as text)
end run

on writeFixture(filePath, fixtureText)
	-- Not atomic, so an existing file keeps its permissions and identity.
	set written to (current application's NSString's stringWithString:fixtureText)'s writeToFile:filePath atomically:false encoding:(current application's NSUTF8StringEncoding) |error|:(missing value)
	if not (written as boolean) then error "Could not write fixture " & filePath
end writeFixture

on creditEvent(percent, hasCredits, total)
	return "{\"timestamp\":\"1970-01-01T00:01:40Z\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":" & percent & "},\"secondary\":null,\"credits\":{\"has_credits\":" & hasCredits & ",\"unlimited\":false}},\"info\":{\"last_token_usage\":{\"input_tokens\":100000,\"cached_input_tokens\":0,\"output_tokens\":0},\"total_token_usage\":{\"total_tokens\":" & total & "}}}}" & linefeed
end creditEvent

on testAccounting(f, tmp, root)
	set week to f's makeRow("Claude", "7d", 20, 1104800, 0, 600000)
	set shortRow to f's makeRow("Claude", "5h", 20, 601000, 0, 600000)
	set longRow to f's makeRow("Claude", "30d", 20, 2593000, 0, 600000)
	set unknownWeek to f's makeRow("Claude", "7d", 20, missing value, 0, 600000)
	my check("5h only uses trailing week", item 1 of (f's accountingPeriod({shortRow}, "Claude", 600000)), -4800)
	my check("5h and 7d use weekly reset", item 1 of (f's accountingPeriod({shortRow, week}, "Claude", 600000)), 500000)
	my check("30d cannot override 7d", item 1 of (f's accountingPeriod({shortRow, week, longRow}, "Claude", 600000)), 500000)
	my check("unknown weekly reset ignores 30d", item 1 of (f's accountingPeriod({unknownWeek, longRow}, "Claude", 600000)), -4800)
	my check("expired reset falls back", item 1 of (f's accountingPeriod({shortRow, week}, "Claude", 1200000)), 595200)
	set gem to f's makeRow("agy Gemini", "7d", 20, 1104800, 0, 600000)
	set otherGroup to f's makeRow("agy Claude/GPT", "7d", 20, 1105800, 0, 600000)
	my check("one Agy period from Gemini", item 1 of (f's accountingPeriod({otherGroup, gem}, "Agy", 600000)), 500000)
	my check("Agy without Gemini weekly uses trailing week", item 1 of (f's accountingPeriod({otherGroup}, "Agy", 600000)), -4800)
	my check("ProLite half month", |subscription_usd| of (f's planDetails("Codex", "prolite", missing value, 1314900)), 50)
	set belowPace to {f's makeRow("Claude", "7d", 25, 604800, 0, 302400), f's makeRow("agy Claude/GPT", "7d", 90, 604800, 0, 302400), f's makeRow("agy Gemini", "7d", 75, 604800, 0, 302400)}
	my check("below pace charges elapsed time", item 2 of (f's accountingPeriod(belowPace, "Claude", 302400)), 302400)
	my check("above pace charges quota used, Gemini row for Agy", item 2 of (f's accountingPeriod(belowPace, "Agy", 302400)), 453600)
	my check("no weekly row charges seven days", item 2 of (f's accountingPeriod(belowPace, "Codex", 302400)), 604800)
	my check("expired weekly row charges seven days", item 2 of (f's accountingPeriod({f's makeRow("Claude", "7d", 25, 100, 0, 302400)}, "Claude", 302400)), 604800)
	my check("unknown plan", |subscription_usd| of (f's planDetails("Codex", "Enterprise", missing value, 3600)), -1)
	my check("ambiguous Max", |subscription_usd| of (f's planDetails("Claude", "max", missing value, 3600)), -1)
	my check("ambiguous Ultra", |subscription_usd| of (f's planDetails("Agy", "Google AI Ultra", missing value, 3600)), -1)
	my check("monthly override", |subscription_usd| of (f's planDetails("Claude", "max", 42, 2629800)), 42)
	repeat with ag in {"Claude", "Codex", "Agy"}
		my check("invalid " & ag & " tier rejected", |plan| of (f's planDetails(contents of ag, "private@example.invalid", missing value, 3600)), "")
	end repeat
	my writeFixture(tmp & "/agy-plan", "100000" & linefeed & "private@example.invalid")
	my check("fresh cached email rejected", f's agyPlan(tmp, 100001, false), "")
	do shell script "/usr/bin/perl -e 'print 100000, chr(10), chr(65) x 1000000' > " & quoted form of (tmp & "/agy-plan")
	my check("oversized cached tier cannot hide quota", f's agyPlan(tmp, 100001, false) is "", true)

	set savedOverride to f's costAnalysisOverride
	set offDir to tmp & "/switch"
	do shell script "mkdir " & quoted form of offDir
	set planRow to {|plan|:"prolite"} & f's makeRow("Codex", "7d", 25, 0, 0, 0)
	set f's costAnalysisOverride to false
	set offRow to item 1 of (f's addCosts({planRow}, f's nowEpoch(), offDir, offDir))
	set noCosts to {|api_usd|:"none", |subscription_usd|:"none", |calculating|:"none"}
	set scanCheck to "test -e " & quoted form of (offDir & "/Codex-tokens-v2") & " && echo scanned || echo skipped"
	my check("analysis off keeps the plan without scanning", {|plan| of offRow, |api_usd| of (offRow & noCosts), |subscription_usd| of (offRow & noCosts), |calculating| of (offRow & noCosts), do shell script scanCheck}, {"Pro 100", "none", "none", "none", "skipped"})
	set f's costAnalysisOverride to true
	set onRow to item 1 of (f's addCosts({planRow}, f's nowEpoch(), offDir, offDir))
	my check("analysis on scans", {|plan| of onRow, |api_usd| of onRow, |calculating| of onRow, do shell script scanCheck}, {"Pro 100", 0, false, "scanned"})
	set f's costAnalysisOverride to missing value
	my check("analysis defaults to on", {f's costAnalysisOn(missing value), f's costAnalysisOn(current application's NSDictionary's dictionary()), f's costAnalysisOn(current application's NSDictionary's dictionaryWithObject:false forKey:"costAnalysis")}, {true, true, false})
	set f's costAnalysisOverride to savedOverride

	set claudeDir to tmp & "/.claude/projects/test/nested"
	set codexDir to tmp & "/.codex/sessions/2026/01/01"
	do shell script "mkdir -p " & quoted form of claudeDir & " " & quoted form of codexDir
	set logA to claudeDir & "/a.jsonl"
	set logB to claudeDir & "/b.jsonl"
	set prefixText to "{\"timestamp\":\"1970-01-01T00:01:40Z\",\"type\":\"assistant\",\"requestId\":\"r\",\"message\":{\"model\":\"claude-haiku-5-5\",\"id\":\""
	set writes to "\",\"usage\":{\"cache_creation_input_tokens\":100,\"cache_creation\":{\"ephemeral_1h_input_tokens\":40},\"cache_read_input_tokens\":100,\"output_tokens\":10,\"input_tokens\":"
	set firstLine to prefixText & "a" & writes & "99800}}}" & linefeed
	set secondLine to prefixText & "b" & writes & "99801}}}" & linefeed
	my writeFixture(logA, prefixText & "a" & writes & "1}}}" & linefeed & firstLine)
	my writeFixture(logB, firstLine & text 1 thru -2 of secondLine)
	my check("budget exhaustion never reports partial total", |calculating| of (f's scanUsage("Claude", tmp, tmp, 100, 101, 0)), true)
	set scan to f's scanUsage("Claude", tmp, tmp, 100, 101, 5)
	my check("Claude dedupe, last value, split writes, 100k and partial line", |api_usd| of scan, 0.0100015)
	do shell script "echo >> " & quoted form of logB
	set scan to f's scanUsage("Claude", tmp, tmp, 100, 101, 5)
	my check("Claude completed line over 100k", |api_usd| of scan, 0.0600095)
	set brokenLine to prefixText & "broken" & writes & "bad}}}" & linefeed
	do shell script "printf %s " & quoted form of brokenLine & " >> " & quoted form of logA
	set scan to f's scanUsage("Claude", tmp, tmp, 100, 101, 5)
	my check("malformed complete assistant marks known sum", {|api_usd| of scan, |lower_bound| of scan}, {0.0600095, true})
	my check("Claude bound survives cursor reuse", |lower_bound| of (f's scanUsage("Claude", tmp, tmp, 100, 102, 5)), true)
	my check("Claude bound expires with record", |lower_bound| of (f's scanUsage("Claude", tmp, tmp, 101, 102, 5)), false)
	my writeFixture(logB, "")
	my writeFixture(logA, "{\"type\":\"assistant\",\"timestamp\":\"1970-01-01T00:01:40Z\",\"message\":{\"model\":\"other\",\"usage\":{\"input_tokens\":5,\"cache_creation_input_tokens\":0,\"cache_read_input_tokens\":0,\"output_tokens\":0}}}" & linefeed)
	set scan to f's scanUsage("Claude", tmp, tmp, 100, 101, 5)
	my check("truncate removes old totals and unknown price sets bound", {|api_usd| of scan, |lower_bound| of scan}, {0, true})

	set rollout to codexDir & "/rollout-a.jsonl"
	set ctx to "{\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-6.2-sol\"}}" & linefeed
	set tokenPrefix to "{\"timestamp\":\"1970-01-01T00:01:40Z\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"plan_type\":\"prolite\"},\"info\":{\"last_token_usage\":{\"output_tokens\":10,\"reasoning_output_tokens\":5,\"cached_input_tokens\":1000,\"input_tokens\":"
	set regular to tokenPrefix & "272000},\"total_token_usage\":{\"total_tokens\":1}}}}" & linefeed
	set longer to tokenPrefix & "272001},\"total_token_usage\":{\"total_tokens\":2}}}}" & linefeed
	my writeFixture(rollout, ctx & regular)
	my writeFixture(codexDir & "/rollout-b.jsonl", ctx & regular)
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 101, 5)
	my check("Codex copied event and exact 272k threshold", {|api_usd| of scan, |log_plan| of scan}, {0.5422, "prolite"})
	do shell script "printf %s " & quoted form of (regular & longer) & " >> " & quoted form of rollout
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 101, 5)
	my check("append retains context and previous total, long whole request", |api_usd| of scan, 1.626554)
	my writeFixture(tmp & "/Codex-tokens-v2", "corrupt")
	my check("corrupt state rebuilt", |api_usd| of (f's scanUsage("Codex", tmp, tmp, 100, 101, 5)), 1.626554)
	my check("period excludes earlier usage", |api_usd| of (f's scanUsage("Codex", tmp, tmp, 101, 102, 5)), 0)
	set corruptPlan to "use Digest::SHA qw(sha256_hex);
open my $in, '<', $ARGV[0] or die;
<$in>;
my $body = do {local $/; <$in>};
$body =~ s/prolite/private\\@example.invalid/g or die;
open my $out, '>', $ARGV[0] or die;
print {$out} sha256_hex($body), chr(10), $body;"
	do shell script "/usr/bin/perl -e " & quoted form of corruptPlan & " -- " & quoted form of (tmp & "/Codex-tokens-v2")
	my check("checksummed state cannot supply invalid plan", |log_plan| of (f's scanUsage("Codex", tmp, tmp, 100, 102, 5)), "")
	set brokenLine to tokenPrefix & "\"bad\"},\"total_token_usage\":{\"total_tokens\":3}}}}" & linefeed
	do shell script "printf %s " & quoted form of brokenLine & " >> " & quoted form of rollout
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 102, 5)
	my check("bad Codex count preserves known sum as bound", {|api_usd| of scan, |lower_bound| of scan}, {1.626554, true})
	my check("Codex bound survives cursor reuse", |lower_bound| of (f's scanUsage("Codex", tmp, tmp, 100, 103, 5)), true)
	my check("Codex bound expires with record", |lower_bound| of (f's scanUsage("Codex", tmp, tmp, 101, 103, 5)), false)
	my writeFixture(rollout, ctx & regular)
	my check("truncation clears malformed record", |lower_bound| of (f's scanUsage("Codex", tmp, tmp, 100, 103, 5)), false)
	set partialUsage to "{\"timestamp\":\"1970-01-01T00:01:40Z\",\"payload\":{\"type\":\"token_count\",\"info\":{\"last_token_usage\":{\"input_tokens\":1000,\"output_tokens\":10},\"total_token_usage\":{\"total_tokens\":4}}}}" & linefeed
	my writeFixture(rollout, ctx & regular & partialUsage)
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 103, 5)
	my check("missing cached count is not priced as uncached", {|api_usd| of scan, |lower_bound| of scan}, {0.5422, true})
	set impossibleUsage to "{\"timestamp\":\"1970-01-01T00:01:40Z\",\"payload\":{\"type\":\"token_count\",\"info\":{\"last_token_usage\":{\"input_tokens\":10,\"cached_input_tokens\":20,\"output_tokens\":10},\"total_token_usage\":{\"total_tokens\":5}}}}" & linefeed
	my writeFixture(rollout, ctx & regular & impossibleUsage)
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 103, 5)
	my check("cached count above input marks bound", {|api_usd| of scan, |lower_bound| of scan}, {0.5422, true})
	-- 100k uncached sol input is $0.20. Only the request below 100%, and the one without credits, count.
	my writeFixture(rollout, ctx & my creditEvent("99.0", "true", 11) & my creditEvent("100.0", "true", 12) & my creditEvent("100.0", "false", 13))
	my writeFixture(codexDir & "/rollout-b.jsonl", "")
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 103, 5)
	my check("credit-billed requests are excluded", {|api_usd| of scan, |lower_bound| of scan}, {0.4, false})
	my writeFixture(rollout, ctx & regular)
	my writeFixture(codexDir & "/rollout-b.jsonl", ctx & regular)
	my check("rewritten log before deletion", |api_usd| of (f's scanUsage("Codex", tmp, tmp, 100, 103, 5)), 0.5422)
	do shell script "rm " & quoted form of rollout & " " & quoted form of (codexDir & "/rollout-b.jsonl")
	set scan to f's scanUsage("Codex", tmp, tmp, 100, 103, 5)
	my check("deleted logs keep counted usage", {|api_usd| of scan, |lower_bound| of scan}, {0.5422, false})
	my check("deleted log usage expires with period", |api_usd| of (f's scanUsage("Codex", tmp, tmp, 101, 103, 5)), 0)
	my testAgyCosts(f, tmp, root)
end testAccounting

on testAgyCosts(f, tmp, root)
	set dbDir to tmp & "/.gemini/antigravity-cli/conversations"
	set dbPath to dbDir & "/fixture.db"
	set generator to "use DBI;
use POSIX ();
my $db = DBI->connect(\"dbi:SQLite:dbname=$ARGV[0]\",'','',{RaiseError=>1});
$db->do('PRAGMA journal_mode=WAL');
$db->do('CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB)');
$db->do('CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB)');
$db->do('PRAGMA wal_checkpoint(TRUNCATE)');
sub blob { pack('CC',$_[0]*8+2,length($_[1])).$_[1] }
my $n=0;
for my $model ('gemini-4-neon','claude-unlisted-high','gemini-4-neon-d') {
    my $u=pack('C*',16,10,24,5,40,2,72,3,80,2);
    my $ts=pack('C*',8,100+ ++$n);
    my $call=blob(4,$u).pack('CCC',154,1,length($model)).$model;
    $call.=pack('CCC',138,1,length($u)+2).blob(2,$u);
    $db->do('INSERT INTO steps(metadata) VALUES(?)',undef,blob(7,$ts).blob(9,$u));
    $db->do('INSERT INTO gen_metadata(data) VALUES(?)',undef,blob(1,$call));
}
# Simulate an uncheckpointed writer without leaving a running test process.
POSIX::_exit(0);"
	do shell script "mkdir -p " & quoted form of dbDir & " && /usr/bin/perl -e " & quoted form of generator & " -- " & quoted form of dbPath
	set hashCmd to "cd " & quoted form of dbDir & " && test -s fixture.db-wal && /usr/bin/shasum -a 256 *"
	set beforeHash to do shell script hashCmd
	set scan to f's scanUsage("Agy", tmp, tmp, 101, 102, 5)
	my check("WAL calls, mirrored protobuf, thinking, timestamps and Gemini only", {|api_usd| of scan, |lower_bound| of scan}, {0.0001053, false})
	set scan to f's scanUsage("Agy", tmp, tmp, 101, 103, 5)
	my check("Neon-d unpriced", |lower_bound| of scan, true)
	my check("read-only including WAL and SHM", do shell script hashCmd, beforeHash)

	set appDir to quoted form of (tmp & "/.gemini/antigravity/conversations")
	do shell script "mkdir -p " & appDir & " && cp " & quoted form of dbDir & "/fixture.db* " & appDir
	my check("conversation in both CLI and app counted once", |api_usd| of (f's scanUsage("Agy", tmp, tmp, 101, 102, 5)), 0.0001053)
	do shell script "cd " & appDir & " && for x in '' -wal -shm; do mv fixture.db$x app.db$x; done"
	my check("app conversation added", |api_usd| of (f's scanUsage("Agy", tmp, tmp, 101, 102, 5)), 0.0002106)
	do shell script "cp " & appDir & "/app.db* " & quoted form of dbDir
	my check("app conversation copied to the CLI folder counted once", |api_usd| of (f's scanUsage("Agy", tmp, tmp, 101, 102, 5)), 0.0002106)
	do shell script "rm " & quoted form of dbDir & "/app.db*; rm -r " & appDir

	set fakeBin to tmp & "/probe"
	do shell script "mkdir " & quoted form of fakeBin
	set oldPrefix to f's PATH_PREFIX
	set f's PATH_PREFIX to "PATH=" & quoted form of (fakeBin & ":/bin:/usr/bin") & " "
	my writeFixture(fakeBin & "/agy", "#!/usr/bin/perl
use JSON::PP;
my $cmd = decode_json($ARGV[1])->{statusLine}{command};
my $tier = $ENV{INTERRUPT} ? 'private@example.invalid' : 'Google AI Pro';
open my $pipe, '|-', '/bin/sh', '-c', $cmd or die;
print {$pipe} encode_json({email=>'private@example.invalid',plan_tier=>$tier});
close $pipe or die;
open my $s, '<', '../status' or die;
my $filtered = do {local $/; <$s>};
die unless $filtered eq ($ENV{INTERRUPT} ? '' : $tier);
exit unless $ENV{INTERRUPT};
$SIG{HUP}=$SIG{TERM}='IGNORE';
open my $fh,'>', '../../ready' or die;
print {$fh} join(' ',$$,getppid,$ENV{SUPERVISOR},$ENV{OWNER});
close $fh;
sleep 20;")
	do shell script "chmod +x " & quoted form of (fakeBin & "/agy")
	my check("probe extracts plan only", f's agyPlan(tmp, 100000, true), "Google AI Pro")
	set interruptTest to "use POSIX qw(WNOHANG);
my ($test,$dir,$target,$signal)=@ARGV;
chdir $dir or die;
unlink 'ready';
my $owner=fork(); die unless defined $owner;
if (!$owner) {
    open STDOUT,'>','/dev/null';
    open STDERR,'>','/dev/null';
    exec '/usr/bin/osascript',$test,$dir,'probe-interrupt';
    die;
}
for (1..100) {last if -s 'ready'; select undef,undef,undef,.05}
open my $fh,'<','ready' or die 'probe did not start';
my ($agy,$expect,$supervisor,$reported)=split ' ',<$fh>;
die 'unexpected probe tree' unless $reported == $owner && $supervisor > 1 && $expect > 1 && $agy > 1;
kill $signal, ($target eq 'owner' ? $owner : $target eq 'expect' ? $expect : $supervisor) or die;
my $done;
for (1..100) {
    $done ||= waitpid($owner,WNOHANG)==$owner;
    if ($done && !kill(0,$agy) && !kill(0,$expect) && !kill(0,$supervisor) && !glob('agy.????????')) {
        print 'clean'; exit;
    }
    select undef,undef,undef,.05;
}
print 'leftover: ',join(' ',grep {kill 0,$_} ($owner,$supervisor,$expect,$agy)), ' ',scalar glob('agy.????????');"
	repeat with targetName in {"owner", "supervisor", "expect"}
		repeat with signalName in {"TERM", "KILL"}
			set cmd to "/usr/bin/perl -e " & quoted form of interruptTest & " -- " & quoted form of (root & "/tests/test_fetch.applescript") & " " & quoted form of tmp & " " & targetName & " " & signalName
			my check("probe cleanup " & targetName & " " & signalName, do shell script cmd, "clean")
		end repeat
	end repeat
	do shell script "cd " & quoted form of tmp & " && mkdir -p agy.Ab123456/empty && touch agy.Ab123456/status agy.Ab123456/keep"
	f's clearOldProbes(tmp)
	my check("old status removed without unrelated files", do shell script "cd " & quoted form of tmp & " && test ! -e agy.Ab123456/status && test -f agy.Ab123456/keep && echo ok", "ok")
	my writeFixture(fakeBin & "/agy", "#!/bin/sh
exit 1")
	my check("probe failure keeps plan", f's agyPlan(tmp, 190000, true), "Google AI Pro")
	set saved to f's readFile(tmp & "/agy-plan")
	my check("plan cache contains only timestamp and tier", paragraphs of saved, {"190000", "Google AI Pro"})
	f's agyPlan(tmp, 191000, true)
	my check("probe backs off", f's readFile(tmp & "/agy-plan"), saved)
	my check("probe removed raw files", do shell script "find " & quoted form of tmp & " -name status", "")
	set f's PATH_PREFIX to oldPrefix
end testAgyCosts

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
		my testAutoStart(f, tmpDir)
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

-- 0 on success, otherwise the error number
on deadlineExit(f, cmd, timeoutSec)
	try
		f's runWithDeadline(cmd, timeoutSec)
	on error number errNum
		return errNum
	end try
	return 0
end deadlineExit

on testDeadlines(f, tempHome)
	set pidFile to quoted form of (tempHome & "/helper.pid")
	set startedAt to f's nowEpoch()
	set exitCode to my deadlineExit(f, "/bin/sleep 12 & echo $! > " & pidFile & "; exit 0", 1)
	my check("open stdout after parent exit times out", exitCode, 143)
	my check("open stdout respects deadline", (f's nowEpoch()) - startedAt < 6, true)
	set helperState to do shell script "helper=$(cat " & pidFile & ") && if kill -0 \"$helper\" 2>/dev/null; then echo alive; else echo gone; fi"
	my check("stdout-holding grandchild is gone", helperState, "gone")
	set exitCode to my deadlineExit(f, "/usr/bin/perl -e 'print q(x) x 1048577'", 5)
	my check("oversized output fails", exitCode, 65)
	set exitCode to my deadlineExit(f, "printf failed; exit 42", 5)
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
	set lims to f's codexLive("codex")
	set rows to f's codexRowsFromLimits(lims, 0)
	my check("delayed top-level numeric RPC reply", |remaining| of item 1 of rows, 69)
	my check("client closes stdin on reply", my trimFixture(f, closedPath), "delayed")
	repeat with modeName in {"nonzero", "error", "empty", "partial"}
		my writeFixture(modePath, contents of modeName)
		my check("live rejects " & modeName, f's codexLive("codex") is missing value, true)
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
	my check("no live report falls back", f's claudeLiveRows(1100), {})
	set stalePath to quoted form of (binDir & "/claude")
	do shell script "rm " & stalePath
	-- Only -p /usage may be answered: anything else would send a prompt.
	my writeFixture(binDir & "/claude", "#!/bin/sh" & linefeed & "[ \"$1 $2\" = '-p /usage' ] && exec /bin/cat \"$HOME/claude.jsonl\"" & linefeed)
	do shell script "chmod +x " & stalePath
	set liveHead to "{\"type\":\"system\"}" & linefeed & "{\"type\":\"assistant\",\"usage_report\":{\"rate_limits\":{\"limits\":["
	my writeFixture(tempHome & "/claude.jsonl", liveHead & "{\"kind\":\"session\",\"percent\":20,\"resets_at\":\"1970-01-01T01:00:00+00:00\"},{\"kind\":\"weekly_all\",\"percent\":6,\"resets_at\":null},{\"kind\":\"weekly_scoped\",\"percent\":99}]}}}" & linefeed)
	set liveRows to f's claudeLiveRows(1100)
	my check("live usage gives both windows", {count of liveRows, |label| of item 1 of liveRows, |remaining| of item 1 of liveRows, |reset| of item 1 of liveRows, |age| of item 1 of liveRows, |label| of item 2 of liveRows, |remaining| of item 2 of liveRows, |reset| of item 2 of liveRows}, {2, "5h", 80, 3600, 0, "7d", 94, 0})
	repeat with badReport in {liveHead, "{\"usage_report\":{\"rate_limits\":null}}", liveHead & "{\"kind\":\"session\",\"percent\":\"x\"}]}}}"}
		my writeFixture(tempHome & "/claude.jsonl", badReport & linefeed)
		my check("malformed live usage falls back", f's claudeLiveRows(1100), {})
	end repeat
	do shell script "rm " & stalePath & " && ln -s /usr/bin/true " & stalePath
	my writeFixture(snapshotFile, "{\"captured_at\":100,\"rate_limits\":{}}")
	my check("valid empty snapshot", |error| of item 1 of (f's claudeRows(snapshotFile, 100)), "no_data")
	-- five_hour disappears from the snapshot once its window has reset
	set weeklyOnly to {f's makeRow("Claude", "7d", 37, 9000, 1001, 1100), f's makeRow("Codex", "7d", 5, 9000, 1001, 1100)}
	set oldCache to snapshotFile & ".old-cache"
	my writeFixture(oldCache, "{\"updated\":900,\"rows\":[{\"agent\":\"Claude\",\"label\":\"5h\",\"used\":40,\"reset\":1000,\"age\":10,\"error\":\"\"}]}")
	set kept to f's keepClaudeRows(weeklyOnly, oldCache, 1100)
	my check("reset 5h window stays listed", {count of kept, |label| of item 1 of kept, |remaining| of item 1 of kept, |reset_expired| of item 1 of kept}, {3, "5h", 100, true})
	set kept to f's keepClaudeRows(weeklyOnly, oldCache, 950)
	my check("running 5h window keeps its last value and age", {|remaining| of item 1 of kept, |reset_expired| of item 1 of kept, |age| of item 1 of kept}, {60, false, 60})
	my check("fresh 5h row wins", count of (f's keepClaudeRows({f's makeRow("Claude", "5h", 1, 2000, 1001, 1100)} & weeklyOnly, oldCache, 1100)), 3)
	my writeFixture(oldCache, "{\"updated\":900,\"rows\":[]}")
	my check("no earlier 5h row adds nothing", count of (f's keepClaudeRows(weeklyOnly, oldCache, 1100)), 2)
	-- A failed live read must not fall back to a snapshot older than the last good rows.
	my writeFixture(oldCache, "{\"updated\":1000,\"rows\":[{\"agent\":\"Claude\",\"label\":\"5h\",\"used\":20,\"reset\":5000,\"age\":0,\"error\":\"\"},{\"agent\":\"Claude\",\"label\":\"7d\",\"used\":6,\"reset\":9000,\"age\":0,\"error\":\"\"}]}")
	repeat with oldRead in {f's makeRow("Claude", "7d", 3, 9000, 500, 1100), f's errorRow("Claude", "no_snapshot", "")}
		set kept to f's keepClaudeRows({contents of oldRead, item 2 of weeklyOnly}, oldCache, 1100)
		my check("newer published rows beat an older read", {count of kept, |remaining| of item 1 of kept, |remaining| of item 2 of kept, |age| of item 2 of kept, |agent| of item 3 of kept}, {3, 80, 94, 100, "Codex"})
	end repeat
	my check("newer read replaces published rows", |remaining| of item 1 of (f's keepClaudeRows({f's makeRow("Claude", "5h", 30, 5000, 1100, 1100)} & weeklyOnly, oldCache, 1100)), 70)
	my check("absent Claude stays absent", count of (f's keepClaudeRows({f's absentRow("Claude")}, oldCache, 1100)), 1)
	do shell script "rm " & quoted form of oldCache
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
