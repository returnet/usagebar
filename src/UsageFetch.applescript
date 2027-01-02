use AppleScript version "2.4"
use framework "Foundation"
use scripting additions

-- UsageFetch: collects Claude / Codex / agy quota into ~/Library/Caches/UsageBar/usage.json.
-- Read-only. Run in the background by UsageBar: osascript fetch.scpt
-- Sources: claude -p /usage (status line snapshot fallback), codex app-server account/rateLimits/read (log fallback), agy -p /usage.
-- Without a CLI, the copy or data in the Claude, ChatGPT or Antigravity app is used instead (cliCommand, claudeAppRows, agyAppRows).

property WARN_FLOOR : 15
property CRIT_FLOOR : 5
property CLAUDE_TIMEOUT : 10
property CODEX_TIMEOUT : 20
property AGY_TIMEOUT : 60
property hiddenOverride : missing value -- tests only: stands in for the app's hiddenAgents pref
property costAnalysisOverride : missing value -- tests only: overrides the app's costAnalysis pref
property AGY_APP_TIMEOUT : 25
property PATH_PREFIX : "PATH=/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH "
property startedReads : {} -- {command, task} for reads that are already running
property AUTOSTART_TIMEOUT : 30
property AUTOSTART_RETRY : 900 -- at most one start attempt in this many seconds
property APP_FOLDERS : {"/Applications", "~/Applications"} -- searched only when a CLI is missing

on run argv
	set cdir to my cacheDir()
	set ownerToken to my takeLock(cdir)
	if ownerToken is missing value then return "busy"
	try
		my clearOldProbes(cdir)
		set nowE to my nowEpoch()
		set rowList to my collectRows(nowE)
		try
			set rowList to my autoStartClaude(rowList, cdir, nowE)
		end try
		try
			set rowList to my keepClaudeRows(rowList, cdir & "/usage.json", nowE)
		end try
		try
			set rowList to my addCosts(rowList, nowE, cdir, current application's NSHomeDirectory() as text)
		end try
		return my publishRows(cdir, ownerToken, rowList, nowE)
	on error errMsg number errNum
		my releaseLock(cdir, ownerToken)
		error errMsg number errNum
	end try
end run

-- Agents switched off in the menu are not read at all.
on collectRows(nowE)
	set hiddenNames to my hiddenAgents()
	my startReads(hiddenNames, nowE)
	set rowList to {}
	repeat with nameRef in {"Claude", "Codex", "agy"}
		set agentName to contents of nameRef
		if agentName is not in hiddenNames then
			try
				set rowList to rowList & my agentRows(agentName, nowE)
			on error
				set end of rowList to my errorRow(agentName, "read_failed", "")
			end try
		end if
	end repeat
	return rowList
end collectRows

-- The CLIs mostly wait for the network, so let them all wait at once. agentRows then
-- asks for the same commands and gets the ones already running.
on startReads(hiddenNames, nowE)
	set startedReads to {}
	if "Claude" is not in hiddenNames then
		try
			set claudeCmd to my claudeCommand(nowE)
			if claudeCmd is not "" then my startRead(my claudeUsageCommand(claudeCmd), CLAUDE_TIMEOUT, "")
		end try
	end if
	if "Codex" is not in hiddenNames then
		try
			set codexCmd to my cliCommand("codex")
			if codexCmd is not "" then my startRead(my codexServerCommand(codexCmd), CODEX_TIMEOUT, my codexRequests())
		end try
	end if
	if "Agy" is not in hiddenNames then
		try
			if my cliExists("agy") then my startRead(my agyUsageCommand(), AGY_TIMEOUT, "")
		end try
	end if
end startReads

on startRead(cmd, timeoutSec, rpcRequests)
	set end of startedReads to {cmd, my startTask(cmd, timeoutSec, rpcRequests)}
end startRead

on agentRows(agentName, nowE)
	if agentName is "Codex" then return my codexRows(nowE, true)
	if agentName is "agy" then return my agyRows(nowE)
	set liveRows to my claudeLiveRows(nowE)
	if liveRows is not {} then return liveRows
	return my claudeStoredRows(nowE)
end agentRows

on hiddenAgents()
	if hiddenOverride is not missing value then return hiddenOverride
	try
		set prefs to current application's NSUserDefaults's standardUserDefaults()'s persistentDomainForName:"local.usagebar.UsageBar"
		return (prefs's objectForKey:"hiddenAgents") as list
	end try
	return {}
end hiddenAgents

-- Keep the last published Claude rows when they are newer than what was just read,
-- such as a stale status line snapshot after a failed live read.
-- Claude Code also omits five_hour once that window resets, until its next response.
-- Carry the last published 5h row so it reads as reset instead of vanishing.
on keepClaudeRows(rowList, cachePath, nowE)
	if rowList is {} then return rowList
	set firstRow to item 1 of rowList
	if |agent| of firstRow is not "Claude" or |absent| of firstRow then return rowList
	-- Nothing published can be newer than a 5h row read just now.
	if |error| of firstRow is "" and |label| of firstRow is "5h" and |age| of firstRow = 0 then return rowList
	set previousCache to my parseJSON(my readFile(cachePath))
	set keptRows to {}
	set keptSession to {}
	set keptCapture to -1
	repeat with entry in my dictValue(previousCache, "rows")
		set oldRow to contents of entry
		if my dictValue(oldRow, "agent") is "Claude" and my dictValue(oldRow, "error") is "" then
			set captured to missing value
			set snapshotAge to my dictValue(oldRow, "age")
			if my isNumber(snapshotAge) and snapshotAge ≥ 0 then set captured to (my dictValue(previousCache, "updated")) - snapshotAge
			set keptRow to my makeRow("Claude", my dictValue(oldRow, "label"), my dictValue(oldRow, "used"), my dictValue(oldRow, "reset"), captured, nowE)
			if |error| of keptRow is "" then
				set end of keptRows to keptRow
				if |age| of keptRow ≥ 0 then set keptCapture to captured
				if |label| of keptRow is "5h" and |reset| of keptRow > 0 then set keptSession to {keptRow}
			end if
		end if
	end repeat
	set newCapture to -1
	if |error| of firstRow is "" and |age| of firstRow ≥ 0 then set newCapture to nowE - (|age| of firstRow)
	-- One second absorbs rounding in the cached age.
	if keptCapture > newCapture + 1 then
		repeat with r in rowList
			if |agent| of r is not "Claude" then set end of keptRows to contents of r
		end repeat
		return keptRows
	end if
	if |label| of firstRow is "7d" and |error| of firstRow is "" then return keptSession & rowList
	return rowList
end keepClaudeRows

-- ---------------------------------------------------------------- basics

on cacheDir()
	set p to (current application's NSHomeDirectory() as text) & "/Library/Caches/UsageBar"
	set created to current application's NSFileManager's defaultManager()'s createDirectoryAtPath:p withIntermediateDirectories:true attributes:(missing value) |error|:(missing value)
	if not created then error "could not create cache directory " & p
	return p
end cacheDir

on claudeUsageCommand(claudeCmd)
	-- Keep only the two account-wide windows. Drop everything else inside the pipe.
	set filterLimits to "use JSON::PP;
my %keep;
while (my $line = <STDIN>) {
    next unless index($line, '\"usage_report\"') >= 0;
    my $event = eval { decode_json($line) } or next;
    my $report = $event->{usage_report};
    next unless ref($report) eq 'HASH' && ref($report->{rate_limits}) eq 'HASH' && ref($report->{rate_limits}{limits}) eq 'ARRAY';
    for my $limit (@{$report->{rate_limits}{limits}}) {
        next unless ref($limit) eq 'HASH' && $limit->{kind} =~ /\\A(?:session|weekly_all)\\z/;
        $keep{$limit->{kind}} = {percent=>$limit->{percent}, resets_at=>$limit->{resets_at}};
    }
}
print encode_json(\\%keep);"
	return "set -o pipefail; cd " & quoted form of my cacheDir() & " && " & PATH_PREFIX & claudeCmd & " -p /usage --safe-mode --no-session-persistence --verbose --output-format stream-json </dev/null | /usr/bin/perl -e " & quoted form of filterLimits
end claudeUsageCommand

-- A local command: it sends no prompt and uses no tokens. Returns {} on any failure.
on claudeLiveRows(nowE)
	set claudeCmd to my claudeCommand(nowE)
	if claudeCmd is "" then return {}
	set rowList to {}
	try
		set liveLimits to my parseJSON(my runWithDeadline(my claudeUsageCommand(claudeCmd), CLAUDE_TIMEOUT))
		repeat with pair in {{"session", "5h"}, {"weekly_all", "7d"}}
			set win to my dictValue(liveLimits, item 1 of pair)
			if win is not missing value then
				set quotaRow to my makeRow("Claude", item 2 of pair, my dictValue(win, "percent"), my isoToEpoch(my dictValue(win, "resets_at")), nowE, nowE)
				if |error| of quotaRow is "" then set end of rowList to quotaRow
			end if
		end repeat
	on error
		set rowList to {}
	end try
	if rowList is {} and claudeCmd is not "claude" then
		try
			do shell script "/usr/bin/touch " & quoted form of my claudeAppMarker()
		end try
	end if
	return rowList
end claudeLiveRows

-- Opt-in: when the 5h window is over, send the smallest possible prompt to open the next one.
-- Unlike everything else here, this uses quota.
on autoStartClaude(rowList, cdir, nowE)
	if not my autoStartOn() then return rowList
	if not my autoStartDue(rowList, nowE) then return rowList
	set claudeCmd to my claudeCommand(nowE)
	if claudeCmd is "" then return rowList
	set markerPath to cdir & "/claude-autostart"
	try
		set lastTry to (my readFile(markerPath)) as integer
		if nowE - lastTry ≥ 0 and nowE - lastTry < AUTOSTART_RETRY then return rowList
	end try
	-- Record the attempt first, so that a failing command is not run on every refresh.
	set stamp to current application's NSString's stringWithString:(my epochString(nowE))
	if not ((stamp's writeToFile:markerPath atomically:true encoding:4 |error|:(missing value)) as boolean) then return rowList
	my runWithDeadline(my claudeStartCommand(claudeCmd), AUTOSTART_TIMEOUT)
	set liveRows to my claudeLiveRows(my nowEpoch())
	if liveRows is {} then return rowList
	repeat with r in rowList
		if |agent| of r is not "Claude" then set end of liveRows to contents of r
	end repeat
	return liveRows
end autoStartClaude

on autoStartOn()
	try
		set prefs to current application's NSUserDefaults's standardUserDefaults()'s persistentDomainForName:"local.usagebar.UsageBar"
		return (prefs's objectForKey:"autoStartClaude") as boolean
	end try
	return false
end autoStartOn

-- Only on figures read just now: they show the account's quota and no running 5h window.
on autoStartDue(rowList, nowE)
	set isLive to false
	repeat with r in rowList
		if |agent| of r is "Claude" and |error| of r is "" then
			if |label| of r is "5h" and |reset| of r > nowE then return false
			if |label| of r is "7d" and |remaining| of r ≤ 0 then return false
			if |age| of r ≥ 0 and |age| of r < 1 then set isLive to true
		end if
	end repeat
	return isLive
end autoStartDue

on claudeStartCommand(claudeCmd)
	return "cd " & quoted form of my cacheDir() & " && " & PATH_PREFIX & "MAX_THINKING_TOKENS=0 " & claudeCmd & " -p hi --model haiku --effort low --system-prompt 'Reply with OK only.' --tools '' --safe-mode --no-session-persistence </dev/null"
end claudeStartCommand

on claudeAppMarker()
	return my cacheDir() & "/claude-app-signed-out"
end claudeAppMarker

-- The desktop app signs its bundled CLI in only for its own sessions, so on its own the
-- CLI is usually signed out. After a failure, leave it alone for 15 minutes.
on claudeCommand(nowE)
	set claudeCmd to my cliCommand("claude")
	if claudeCmd is "" or claudeCmd is "claude" then return claudeCmd
	set attrs to current application's NSFileManager's defaultManager()'s attributesOfItemAtPath:(my claudeAppMarker()) |error|:(missing value)
	if attrs is not missing value then
		set markerAge to nowE - ((attrs's fileModificationDate()'s timeIntervalSince1970()) as real)
		if markerAge < 900 and markerAge > -900 then return ""
	end if
	return claudeCmd
end claudeCommand

on claudeSnapshotPath()
	return (current application's NSHomeDirectory() as text) & "/.cache/claude-usage/rate_limits.json"
end claudeSnapshotPath

on nowEpoch()
	return (current application's NSDate's |date|()'s timeIntervalSince1970()) as real
end nowEpoch

on guardCommand(cdir)
	set guardPath to quoted form of (cdir & "/fetch.lock.guard")
	return "guard=" & guardPath & "
if [ -L \"$guard\" ] || { [ -e \"$guard\" ] && [ ! -f \"$guard\" ]; }; then
	echo 'invalid fetch lock guard' >&2
	exit 73
fi
exec /usr/bin/lockf -ksw -t 2 \"$guard\" "
end guardCommand

on takeLock(cdir)
	set ownerToken to (current application's NSUUID's UUID()'s UUIDString()) as text
	set lockPath to quoted form of (cdir & "/fetch.lock")
	set cmd to "set -e
if [ -e \"$1\" ] || [ -L \"$1\" ]; then
	[ -d \"$1\" ] && [ ! -L \"$1\" ] || exit 74
	stamp=$(stat -f %m \"$1\")
	now=$(date +%s)
	age=$((now - stamp))
	if [ \"$age\" -ge 0 ] && [ \"$age\" -le 180 ]; then
		if [ ! -f \"$1/owner\" ] || ! IFS= read -r owner < \"$1/owner\" || [ -z \"$owner\" ]; then
			echo 'could not read fetch lock owner' >&2
			exit 74
		fi
		exit 75
	fi
	rm -rf \"$1\"
fi
mkdir \"$1\"
if ! printf '%s\\n' \"$2\" > \"$1/owner\"; then rm -rf \"$1\"; exit 74; fi"
	try
		do shell script my guardCommand(cdir) & "/bin/sh -c " & quoted form of cmd & " sh " & lockPath & " " & quoted form of ownerToken
	on error errMsg number errNum
		if errNum = 75 then return missing value -- live owner or lockf EX_TEMPFAIL
		error errMsg number errNum
	end try
	return ownerToken
end takeLock

-- An empty payload releases without publishing. A superseded owner can do neither.
on finishLock(cdir, ownerToken, jsonText)
	set cmd to "set -e
if [ ! -e \"$1\" ] && [ ! -L \"$1\" ]; then echo superseded; exit 0; fi
[ -d \"$1\" ] && [ ! -L \"$1\" ] || exit 74
if [ ! -f \"$1/owner\" ] || ! IFS= read -r owner < \"$1/owner\" || [ -z \"$owner\" ]; then
	echo 'could not read fetch lock owner' >&2
	exit 74
fi
if [ \"$owner\" != \"$2\" ]; then echo superseded; exit 0; fi
if [ -n \"$3\" ]; then
	printf '%s' \"$3\" > \"$1/next.json\"
	/usr/bin/perl -e 'rename($ARGV[0], $ARGV[1]) or die qq(rename: $!)' -- \"$1/next.json\" \"$4\"
fi
rm -rf \"$1\"
echo ok"
	return do shell script my guardCommand(cdir) & "/bin/sh -c " & quoted form of cmd & " sh " & quoted form of (cdir & "/fetch.lock") & " " & quoted form of ownerToken & " " & quoted form of jsonText & " " & quoted form of (cdir & "/usage.json")
end finishLock

on releaseLock(cdir, ownerToken)
	return my finishLock(cdir, ownerToken, "")
end releaseLock

on jsonObject(txt)
	set d to (current application's NSString's stringWithString:txt)'s dataUsingEncoding:(current application's NSUTF8StringEncoding)
	return current application's NSJSONSerialization's JSONObjectWithData:d options:0 |error|:(missing value)
end jsonObject

on parseJSON(txt)
	set obj to my jsonObject(txt)
	if obj is missing value then return missing value
	return item 1 of ((current application's NSArray's arrayWithObject:obj) as list)
end parseJSON

-- Value for key k of a decoded JSON object. Null and absent keys are missing.
on dictValue(rec, k)
	if class of rec is not record then return missing value
	set d to current application's NSDictionary's dictionaryWithDictionary:rec
	set v to d's objectForKey:k
	if v is missing value then return missing value
	if (v's isKindOfClass:(current application's NSNull)) as boolean then return missing value
	return item 1 of ((current application's NSArray's arrayWithObject:v) as list)
end dictValue

on isNumber(v)
	set valueClass to class of v
	return valueClass is integer or valueClass is real
end isNumber

-- Check the open descriptor before reading, including if the path was replaced.
on readFile(p)
	return my readLimitedFile(p, 1048576)
end readFile

on readLimitedFile(p, byteLimit)
	set reader to "use strict;
use Fcntl qw(O_RDONLY O_NONBLOCK);
use Errno qw(ENOENT);
use Encode qw(decode FB_CROAK LEAVE_SRC);
alarm 5;
sysopen(my $fh, $ARGV[0], O_RDONLY | O_NONBLOCK) or exit($! == ENOENT ? 66 : 74);
my $limit = $ARGV[1];
-f $fh && -s $fh <= $limit or exit 65;
my $bytes = '';
while (length($bytes) <= $limit) {
    my $count = sysread($fh, my $chunk, $limit + 1 - length($bytes));
    defined $count or exit 74;
    last unless $count;
    $bytes .= $chunk;
}
length($bytes) <= $limit or exit 65;
decode('UTF-8', $bytes, FB_CROAK | LEAVE_SRC);
print $bytes;"
	try
		return do shell script "/usr/bin/perl -e " & quoted form of reader & " -- " & quoted form of p & " " & byteLimit without altering line endings
	on error errMsg number errNum
		if errNum = 66 then return missing value
		error errMsg number errNum
	end try
end readLimitedFile

on isoToEpoch(s)
	if class of s is not text then return missing value
	set isoShape to current application's NSPredicate's predicateWithFormat:"SELF MATCHES %@" argumentArray:{"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?(Z|[+-]([01][0-9]|2[0-3])(:?[0-5][0-9])?)"}
	if not (isoShape's evaluateWithObject:s) then return missing value

	-- Parse the fraction separately: NSDateFormatter rounds it to milliseconds.
	set stampText to current application's NSString's stringWithString:s
	set fractionRange to stampText's rangeOfString:"[.][0-9]+" options:1024 -- NSRegularExpressionSearch
	set fractionSecs to 0
	if |length| of fractionRange > 0 then
		set fractionSecs to (stampText's substringWithRange:fractionRange)'s doubleValue()
		set stampText to stampText's stringByReplacingCharactersInRange:fractionRange withString:""
	end if
	set fmt to current application's NSDateFormatter's new()
	fmt's setLocale:(current application's NSLocale's localeWithLocaleIdentifier:"en_US_POSIX")
	-- ISO calendar dates use Gregorian leap years even before the 1582 cutover.
	fmt's setGregorianStartDate:(current application's NSDate's distantPast())
	fmt's setDateFormat:"yyyy-MM-dd'T'HH:mm:ssXXXXX"
	fmt's setLenient:false
	set stampDate to fmt's dateFromString:stampText
	if stampDate is missing value then return missing value
	return ((stampDate's timeIntervalSince1970()) as real) + fractionSecs
end isoToEpoch

on trimText(s)
	return ((current application's NSString's stringWithString:s)'s stringByTrimmingCharactersInSet:(current application's NSCharacterSet's whitespaceAndNewlineCharacterSet())) as text
end trimText

on lowerText(s)
	return ((current application's NSString's stringWithString:s)'s lowercaseString()) as text
end lowerText


-- ---------------------------------------------------------------- row model

on windowLabel(mins)
	if mins is missing value then return "?"
	if not my isNumber(mins) then return missing value
	if mins < 1 or mins > 2147483647 then return missing value
	if mins mod 1 ≠ 0 then return missing value
	set mins to mins as integer
	if mins = 300 then return "5h"
	if mins = 10080 then return "7d"
	if mins mod 1440 = 0 then return ((mins div 1440) as text) & "d"
	if mins mod 60 = 0 then return ((mins div 60) as text) & "h"
	return ((current application's NSNumber's numberWithInteger:mins)'s stringValue() as text) & "m"
end windowLabel

on paceRemaining(lbl, resetE, nowE)
	if resetE is missing value then return -1
	try
		set dur to (text 1 thru -2 of lbl) as integer
		set timeUnit to last character of lbl
		if timeUnit is "d" then
			set dur to dur * 86400
		else if timeUnit is "h" then
			set dur to dur * 3600
		else if timeUnit is "m" then
			set dur to dur * 60
		else
			return -1
		end if
	on error
		return -1
	end try
	if dur ≤ 0 then return -1
	set secsLeft to resetE - nowE
	if secsLeft ≤ 0 or secsLeft > dur + 60 then return -1
	set p to 100 * secsLeft / dur
	if p > 100 then set p to 100
	return p
end paceRemaining

-- group -> {agent, colour key, sub heading}
on groupUI(grp)
	if grp is "Claude" then return {"Claude", "claude", ""}
	if grp is "Codex" then return {"Codex", "codex", ""}
	if grp is "agy Gemini" then return {"Agy", "agy", "Gemini"}
	if grp is "agy Claude/GPT" then return {"Agy", "agy2", "Claude / GPT"}
	if grp is "agy" then return {"Agy", "agy", ""}
	return {grp, "agy", ""}
end groupUI

on makeRow(grp, lbl, used, resetE, captured, nowE)
	if not my isNumber(used) then return my errorRow(grp, "read_failed", "invalid_usage")
	if resetE is not missing value and not my isNumber(resetE) then return my errorRow(grp, "read_failed", "invalid_reset")
	if resetE is not missing value then
		if resetE ≤ 0 or resetE > 253402300799 then set resetE to missing value
	end if
	set used to used as real
	if used < 0 then set used to 0
	if used > 100 then set used to 100
	set resetExpired to resetE is not missing value and resetE ≤ nowE
	if resetExpired then set used to 0
	set rem to 100 - used
	set pc to my paceRemaining(lbl, resetE, nowE)
	if rem ≤ CRIT_FLOOR then
		set sv to "crit"
	else if rem ≤ WARN_FLOOR or (pc ≥ 0 and rem < pc) then
		set sv to "warn"
	else
		set sv to "ok"
	end if
	set snapshotAge to -1
	if my isNumber(captured) then
		if captured ≥ 0 and captured ≤ nowE and captured ≤ 253402300799 then set snapshotAge to nowE - captured
	end if
	set g to my groupUI(grp)
	if resetE is missing value then set resetE to 0
	return {|group|:grp, |agent|:item 1 of g, |key|:item 2 of g, |sub|:item 3 of g, |label|:lbl, |used|:used, |remaining|:rem, |pace|:pc, |state|:sv, |reset|:resetE, |reset_expired|:resetExpired, |age|:snapshotAge, |error|:"", |error_detail|:"", |absent|:false}
end makeRow

on errorRow(grp, code, detail)
	set g to my groupUI(grp)
	return {|group|:grp, |agent|:item 1 of g, |key|:item 2 of g, |sub|:item 3 of g, |label|:"", |used|:-1, |remaining|:-1, |pace|:-1, |state|:"error", |reset|:0, |reset_expired|:false, |age|:-1, |error|:code, |error_detail|:detail, |absent|:false}
end errorRow

-- the agent is not installed here: the menu hides it and greys it out in the options
on absentRow(grp)
	set r to my errorRow(grp, "not_installed", "")
	set |absent| of r to true
	return r
end absentRow

on cliExists(nm)
	try
		do shell script "export " & PATH_PREFIX & "; command -v " & quoted form of nm & " >/dev/null"
		return true
	on error
		return false
	end try
end cliExists

-- The shell word that runs an agent's CLI, or "". The copy bundled in the desktop app is
-- looked up only when PATH has none, so the two are never read together.
on cliCommand(nm)
	if my cliExists(nm) then return nm
	set appPath to my appBinary(nm)
	if appPath is "" then return ""
	return quoted form of appPath
end cliCommand

on appBinary(nm)
	if nm is "claude" then
		-- The app keeps versioned downloads, some with a build folder in between.
		try
			return do shell script "cd " & quoted form of (my claudeAppData() & "/claude-code") & " && /bin/ls -t | while read -r p; do for b in \"$PWD/$p\"/claude.app/Contents/MacOS/claude \"$PWD/$p\"/*/claude.app/Contents/MacOS/claude; do [ -x \"$b\" ] && printf %s \"$b\" && exit; done; done"
		end try
		return ""
	end if
	if nm is "codex" then
		return my appFile({"ChatGPT.app/Contents/Resources/codex-cli/bin/codex", "Codex.app/Contents/Resources/codex"})
	end if
	if nm is "agy" then return my appFile({"Antigravity.app/Contents/Resources/bin/language_server"})
	return ""
end appBinary

on appFile(relativePaths)
	set fm to current application's NSFileManager's defaultManager()
	repeat with folder in APP_FOLDERS
		set folderPath to ((current application's NSString's stringWithString:(contents of folder))'s stringByExpandingTildeInPath()) as text
		repeat with p in relativePaths
			set fullPath to folderPath & "/" & (contents of p)
			if (fm's isExecutableFileAtPath:fullPath) as boolean then return fullPath
		end repeat
	end repeat
	return ""
end appFile

on claudeAppData()
	return (current application's NSHomeDirectory() as text) & "/Library/Application Support/Claude"
end claudeAppData

-- The deadline covers stdout EOF and child exit. RPC stdin stays open until a
-- complete reply to request 2, server exit or expiry.
on runWithDeadline(cmd, timeoutSec)
	return my runSupervised(cmd, timeoutSec, "")
end runWithDeadline

-- Commands started ahead by startReads are finished here. Others run now.
on runSupervised(cmd, timeoutSec, rpcRequests)
	repeat with i from 1 to count of startedReads
		set {startedCmd, startedTask} to item i of startedReads
		if startedCmd is cmd then
			set item i of startedReads to {"", missing value}
			return my finishTask(startedTask)
		end if
	end repeat
	return my finishTask(my startTask(cmd, timeoutSec, rpcRequests))
end runSupervised

on startTask(cmd, timeoutSec, rpcRequests)
	set supervisor to "use strict;
use warnings;
use POSIX qw(setpgid WNOHANG);
my ($cmd, $seconds, $requests) = @ARGV;
die 'invalid collection deadline' unless $seconds > 0;
pipe(my $out, my $writer) or die $!;
pipe(my $reader, my $in) or die $!;
my $pid = fork();
defined $pid or die $!;
if (!$pid) {
    setpgid(0, 0) or die $!;
    close $out;
    close $in;
    open STDIN, '<&', $reader or die $!;
    open STDOUT, '>&', $writer or die $!;
    open STDERR, '>', '/dev/null' or die $!;
    exec '/bin/bash', '-c', $cmd or die $!;
}
close $reader;
close $writer;
setpgid($pid, $pid);  # The child also sets its group before exec.
$SIG{PIPE} = 'IGNORE';
my $terminate = sub {
    my ($exit_code) = @_;
    alarm 0;
    print STDERR 'UsageBar collection deadline expired' if $exit_code == 143;
    kill 'TERM', -$pid;
    for (1..20) {
        waitpid($pid, WNOHANG);
        exit $exit_code unless kill 0, -$pid;
        select undef, undef, undef, 0.1;
    }
    kill 'KILL', -$pid;
    waitpid($pid, 0);
    exit $exit_code;
};
$SIG{ALRM} = sub { $terminate->(143) };
alarm $seconds;
if (length $requests) {
    require IO::Handle;
    require JSON::PP;
    $in->autoflush(1);
    print {$in} $requests;
} else {
    close $in;
}

my ($output, $pending, $total, $matched) = ('', '', 0, 0);
while (1) {
    my $count = sysread($out, my $chunk, 65536);
    $terminate->(65) unless defined $count;
    last unless $count;
    $total += $count;
    $terminate->(65) if $total > 1048576;
    unless (length $requests) { $output .= $chunk; next; }
    next if $matched;
    $pending .= $chunk;
    while ((my $end = index($pending, \"\\n\")) >= 0) {
        my $line = substr($pending, 0, $end + 1, '');
        my $msg = eval { JSON::PP::decode_json($line) };
        next unless ref($msg) eq 'HASH' && exists $msg->{id} && JSON::PP::encode_json([$msg->{id}]) eq '[2]';
        next if exists $msg->{method} || !(exists $msg->{result} || exists $msg->{error});
        $output = $line;
        $matched = 1;
        close $in;
        last;
    }
}
waitpid($pid, 0) == $pid or die $!;
my $status = $?;
alarm 0;
exit(($status & 127) ? 128 + ($status & 127) : $status >> 8) if $status;
print $output;"
	set perlTask to current application's NSTask's alloc()'s init()
	perlTask's setExecutableURL:(current application's NSURL's fileURLWithPath:"/usr/bin/perl")
	perlTask's setArguments:{"-e", supervisor, "--", cmd, (timeoutSec as integer) as text, rpcRequests}
	perlTask's setStandardInput:(current application's NSFileHandle's fileHandleWithNullDevice())
	perlTask's setStandardOutput:(current application's NSPipe's pipe())
	perlTask's setStandardError:(current application's NSPipe's pipe())
	if not ((perlTask's launchAndReturnError:(missing value)) as boolean) then error "Could not start a collection command"
	return perlTask
end startTask

-- The output without its last line break, or an error with the command's exit status.
on finishTask(perlTask)
	set outData to perlTask's standardOutput()'s fileHandleForReading()'s readDataToEndOfFile()
	set errData to perlTask's standardError()'s fileHandleForReading()'s readDataToEndOfFile()
	perlTask's waitUntilExit()
	set exitCode to (perlTask's terminationStatus()) as integer
	if exitCode is not 0 then error my utf8Text(errData) number exitCode
	set outTxt to my utf8Text(outData)
	if outTxt ends with linefeed then
		if outTxt is linefeed then return ""
		return text 1 thru -2 of outTxt
	end if
	return outTxt
end finishTask

on utf8Text(rawData)
	set decoded to current application's NSString's alloc()'s initWithData:rawData encoding:(current application's NSUTF8StringEncoding)
	if decoded is missing value then error "Invalid UTF-8 output"
	return decoded as text
end utf8Text

-- ---------------------------------------------------------------- Claude

on claudeRows(snapPath, nowE)
	if not (my cliExists("claude")) then return {my absentRow("Claude")}
	try
		set raw to my readFile(snapPath)
		if raw is missing value then return {my errorRow("Claude", "no_snapshot", "")}
		set snapshotObject to my jsonObject(raw)
		if snapshotObject is missing value then error "invalid JSON"
		if not (snapshotObject's isKindOfClass:(current application's NSDictionary)) then error "invalid snapshot"
		set limitsObject to snapshotObject's objectForKey:"rate_limits"
		if limitsObject is missing value then error "missing rate_limits"
		if not (limitsObject's isKindOfClass:(current application's NSDictionary)) then error "invalid rate_limits"
		set captureObject to snapshotObject's objectForKey:"captured_at"
		if captureObject is missing value then error "missing captured_at"
		if not (captureObject's isKindOfClass:(current application's NSNumber)) then error "invalid captured_at"
		set captured to item 1 of ((current application's NSArray's arrayWithObject:captureObject) as list)
		if not my isNumber(captured) then error "invalid captured_at"
	on error
		return {my errorRow("Claude", "unreadable_snapshot", "")}
	end try
	set rowList to {}
	repeat with pair in {{"five_hour", "5h"}, {"seven_day", "7d"}}
		set windowObject to limitsObject's objectForKey:(item 1 of pair)
		if windowObject is not missing value then
			set win to item 1 of ((current application's NSArray's arrayWithObject:windowObject) as list)
			set used to my dictValue(win, "used_percentage")
			set end of rowList to my makeRow("Claude", item 2 of pair, used, my dictValue(win, "resets_at"), captured, nowE)
		end if
	end repeat
	if rowList is {} then return {my errorRow("Claude", "no_data", "")}
	return rowList
end claudeRows

-- After a failed live read: the status line snapshot, or the desktop app's own history
-- when that is newer. A recent snapshot is used without opening the history.
on claudeStoredRows(nowE)
	set rowList to my claudeRows(my claudeSnapshotPath(), nowE)
	set firstRow to item 1 of rowList
	set usable to |error| of firstRow is "" and |age| of firstRow ≥ 0
	if usable and |age| of firstRow ≤ 600 then return rowList
	set appRows to my claudeAppRows(my claudeAppData() & "/plan-usage-history.json", nowE)
	if appRows is {} then
		if |absent| of firstRow and my appFile({"Claude.app/Contents/MacOS/Claude"}) is not "" then return {my errorRow("Claude", "no_data", "")}
		return rowList
	end if
	if usable and |age| of firstRow ≤ |age| of item 1 of appRows then return rowList
	return appRows
end claudeStoredRows

-- The desktop app appends a sample whenever it checks the plan's usage. Samples have no
-- reset times, so a window is dropped once it must have reset since the sample.
on claudeAppRows(historyPath, nowE)
	set rowList to {}
	try
		set history to my jsonObject(my readLimitedFile(historyPath, 4000000))
		set sample to (history's objectForKey:"samples")'s lastObject()
		set captured to ((sample's objectForKey:"t")'s doubleValue() as real) / 1000
		set sampleAge to nowE - captured
		if sampleAge < 0 then return {}
		repeat with entry in {{"fh", "5h", 18000}, {"sd", "7d", 604800}}
			set {usageKey, winLabel, winSecs} to contents of entry
			set used to (sample's objectForKey:"u")'s objectForKey:usageKey
			if used is not missing value and sampleAge < winSecs then
				set quotaRow to my makeRow("Claude", winLabel, item 1 of ((current application's NSArray's arrayWithObject:used) as list), missing value, captured, nowE)
				if |error| of quotaRow is "" then set end of rowList to quotaRow
			end if
		end repeat
	on error
		return {}
	end try
	return rowList
end claudeAppRows

-- ---------------------------------------------------------------- Codex

on codexServerCommand(codexCmd)
	return "cd " & quoted form of my cacheDir() & " && " & PATH_PREFIX & "exec " & codexCmd & " app-server"
end codexServerCommand

on codexRequests()
	set r1 to "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"usagebar\",\"version\":\"0.1\"}}}"
	set r2 to "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"params\":{}}"
	set r3 to "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}"
	return r1 & linefeed & r2 & linefeed & r3 & linefeed
end codexRequests

on codexLive(codexCmd)
	try
		set outTxt to my runSupervised(my codexServerCommand(codexCmd), CODEX_TIMEOUT, my codexRequests())
		set msg to my parseJSON(outTxt)
		if my dictValue(msg, "error") is not missing value then return missing value
		return my dictValue(my dictValue(msg, "result"), "rateLimits")
	on error
		return missing value
	end try
end codexLive

-- primary/secondary windows of a Codex rate_limits object; key names differ between
-- the live API (camelCase) and rollout logs (snake_case)
on codexWindowRows(lims, usedKey, minsKey, resetKey, captured, nowE)
	set rowList to {}
	repeat with nm in {"primary", "secondary"}
		set win to my dictValue(lims, contents of nm)
		if win is not missing value then
			set used to my dictValue(win, usedKey)
			set windowMins to my dictValue(win, minsKey)
			set winLabel to my windowLabel(windowMins)
			if winLabel is not missing value then
				set end of rowList to my makeRow("Codex", winLabel, used, my dictValue(win, resetKey), captured, nowE)
			else
				set end of rowList to my errorRow("Codex", "read_failed", "invalid_window")
			end if
		end if
	end repeat
	set rowList to my sortByWindow(rowList)
	if rowList is not {} then
		set planName to my dictValue(lims, "planType")
		if planName is missing value then set planName to my dictValue(lims, "plan_type")
		set planName to my validPlan(planName)
		if planName is not "" then set item 1 of rowList to {|plan|:planName} & (item 1 of rowList)
	end if
	return rowList
end codexWindowRows

on codexRowsFromLimits(lims, nowE)
	return my codexWindowRows(lims, "usedPercent", "windowDurationMins", "resetsAt", nowE, nowE)
end codexRowsFromLimits

on sortByWindow(rowList)
	if (count of rowList) = 2 then
		if |label| of item 1 of rowList is "7d" then return {item 2 of rowList, item 1 of rowList}
	end if
	return rowList
end sortByWindow

-- Inspect complete events in the final 2 MB of each of the five newest rollout files.
on codexFromLogs(nowE)
	set scanTail to "use strict;
use JSON::PP qw(decode_json encode_json);
use Fcntl qw(O_RDONLY O_NONBLOCK);
my $limit = 2000000;
sub read_tail {
    my ($path) = @_;
    sysopen(my $fh, $path, O_RDONLY | O_NONBLOCK) or return;
    -f $fh or return;
    my $size = -s $fh;
    defined $size or return;
    # Include the preceding byte to recognize a line starting exactly at the cutoff.
    my $partial = $size > $limit;
    my $wanted = $partial ? $limit + 1 : $size;
    seek($fh, $size - $wanted, 0) or return;
    my $tail = '';
    while (length($tail) < $wanted) {
        sysread($fh, my $chunk, $wanted - length($tail)) or return;
        $tail .= $chunk;
    }
    return ($tail, $partial);
}
my $read_failed = 0;
for my $path (@ARGV) {
    my ($tail, $partial) = read_tail($path);
    unless (defined $tail) { $read_failed = 1; next; }
    my @lines = split /\\n/, $tail, -1;
    shift @lines if $partial;
    pop @lines;  # Never decode a record that has no terminating newline.
    # The first usable event at a given epoch wins, so scan each file newest record first.
    for my $line (reverse @lines) {
        next unless index($line, 'token_count') >= 0; # Most records are conversation. Do not decode them.
        my $event = eval { decode_json($line) };
        next unless ref($event) eq 'HASH';
        my $payload = $event->{payload};
        next unless ref($payload) eq 'HASH' && ($payload->{type} // '') eq 'token_count';
        next unless ref($payload->{rate_limits}) eq 'HASH';
        print encode_json({timestamp => $event->{timestamp}, limits => $payload->{rate_limits}}), \"\\n\";
    }
}
print 'read_failed' if $read_failed;"
	set cmd to "root=\"$HOME/.codex/sessions\"
logs=(\"$root\"/*/*/*/rollout-*.jsonl(N.om[1,5]))
if (( ! ${#logs} )); then
	# An unsearchable directory can otherwise look exactly like an empty glob.
	[[ ! -d \"$HOME/.codex\" || -x \"$HOME/.codex\" ]] || exit 74
	for folder in \"$root\" \"$root\"/{*,*/*,*/*/*}(N/); do
		[[ ! -d $folder || ( -r $folder && -x $folder ) ]] || exit 74
	done
fi
exec /usr/bin/perl -e " & quoted form of scanTail & " -- \"${logs[@]}\""
	try
		set outTxt to my runWithDeadline(PATH_PREFIX & "exec /bin/zsh -f -c " & quoted form of cmd, 5)
	on error
		return {my errorRow("Codex", "read_failed", "")}
	end try
	set bestEpoch to missing value
	set bestRows to {}
	repeat with ln in paragraphs of outTxt
		set ev to my parseJSON(contents of ln)
		set eventEpoch to my isoToEpoch(my dictValue(ev, "timestamp"))
		if eventEpoch is not missing value and (bestEpoch is missing value or eventEpoch > bestEpoch) then
			set candidateRows to my codexWindowRows(my dictValue(ev, "limits"), "used_percent", "window_minutes", "resets_at", eventEpoch, nowE)
			if my hasQuotaWindow(candidateRows) then
				set bestEpoch to eventEpoch
				set bestRows to candidateRows
			end if
		end if
	end repeat
	if bestRows is {} and outTxt ends with "read_failed" then return {my errorRow("Codex", "read_failed", "")}
	return bestRows
end codexFromLogs

on hasQuotaWindow(rowList)
	repeat with r in rowList
		if (|state| of r) is not "error" then return true
	end repeat
	return false
end hasQuotaWindow

on codexRows(nowE, live)
	set codexCmd to my cliCommand("codex")
	if codexCmd is "" then return {my absentRow("Codex")}
	set liveRows to {}
	if live then
		set lims to my codexLive(codexCmd)
		if lims is not missing value then
			set liveRows to my codexRowsFromLimits(lims, nowE)
			if my hasQuotaWindow(liveRows) then return liveRows
		end if
	end if
	set rowList to my codexFromLogs(nowE)
	if rowList is not {} then return rowList
	if liveRows is not {} then return liveRows
	return {my errorRow("Codex", "no_data", "")}
end codexRows

-- ---------------------------------------------------------------- agy

on parseAgy(txt, nowE)
	set pctShape to current application's NSPredicate's predicateWithFormat:"SELF MATCHES %@" argumentArray:{"([0-9]+([.][0-9]+)?|[.][0-9]+)%"}
	set slots to {missing value, missing value, missing value, missing value}
	repeat with ln in paragraphs of txt
		set cols to ((current application's NSString's stringWithString:(contents of ln))'s componentsSeparatedByString:tab) as list
		if (count of cols) ≥ 2 then
			set grpName to my lowerText(my trimText(item 1 of cols))
			set winName to my lowerText(my trimText(item 2 of cols))
			set baseIdx to 0
			if grpName is "gemini models" then
				set grp to "agy Gemini"
				set baseIdx to 1
			else if grpName is "claude and gpt models" then
				set grp to "agy Claude/GPT"
				set baseIdx to 3
			end if
			set offIdx to -1
			if winName is "five hour limit remaining" then
				set offIdx to 0
				set lbl to "5h"
			else if winName is "weekly limit remaining" then
				set offIdx to 1
				set lbl to "7d"
			end if
			if baseIdx > 0 and offIdx ≥ 0 then
				set pctTxt to ""
				if (count of cols) ≥ 3 then set pctTxt to my trimText(item 3 of cols)
				set windowRow to my errorRow(grp, "read_failed", "invalid_usage")
				set |label| of windowRow to lbl
				-- Agy switches the five-hour window off once the weekly quota is used up.
				if my lowerText(pctTxt) is "disabled" then set |error_detail| of windowRow to "quota_disabled"
				if (pctShape's evaluateWithObject:pctTxt) as boolean then
					set remainingPct to (current application's NSString's stringWithString:pctTxt)'s doubleValue()
					if remainingPct ≤ 100 then
						set resetE to missing value
						if (count of cols) ≥ 4 then set resetE to my isoToEpoch(my trimText(item 4 of cols))
						set windowRow to my makeRow(grp, lbl, 100 - remainingPct, resetE, nowE, nowE)
					end if
				end if
				set item (baseIdx + offIdx) of slots to windowRow
			end if
		end if
	end repeat
	set rowList to {}
	repeat with s in slots
		if contents of s is not missing value then set end of rowList to contents of s
	end repeat
	return rowList
end parseAgy

-- Agy looks for skills in places such as ~/.agents, which can lead into iCloud Drive. macOS then
-- asks the user to let UsageBar in. Reading quota needs none of these folders, so shut them off.
on agySandbox()
	set homePath to current application's NSHomeDirectory()
	set folderRules to ""
	repeat with folderName in {"Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"}
		set folderPath to (homePath's stringByAppendingPathComponent:folderName)
		set folderPath to folderPath's stringByReplacingOccurrencesOfString:"\\" withString:"\\\\"
		set folderPath to (folderPath's stringByReplacingOccurrencesOfString:"\"" withString:"\\\"") as text
		set folderRules to folderRules & " (subpath \"" & folderPath & "\")"
	end repeat
	return "(version 1)(allow default)(deny file-read* file-write*" & folderRules & ")"
end agySandbox

-- "agy usage" gives the same report as print mode, sooner. Older versions lack it.
on agyUsageCommand()
	set boxed to "/usr/bin/sandbox-exec -p " & quoted form of my agySandbox() & " agy "
	return "cd " & quoted form of my cacheDir() & " || exit 1; export " & PATH_PREFIX & "; if " & boxed & "--help 2>&1 </dev/null | /usr/bin/grep -q '^  usage '; then " & boxed & "usage; else " & boxed & "-p /usage; fi"
end agyUsageCommand

on agyRows(nowE)
	if not (my cliExists("agy")) then
		set serverPath to my appBinary("agy")
		if serverPath is "" then return {my absentRow("agy")}
		return my agyAppRows(serverPath, nowE)
	end if
	try
		set outTxt to my runWithDeadline(my agyUsageCommand(), AGY_TIMEOUT)
	on error errMsg number errNum
		if errNum = 143 and errMsg contains "UsageBar collection deadline expired" then return {my errorRow("agy", "timeout", "")}
		if errNum = 127 and not my cliExists("agy") then return {my absentRow("agy")}
		return {my errorRow("agy", "cli_error", errNum as text)}
	end try
	set rowList to my parseAgy(outTxt, nowE)
	if rowList is {} then return {my errorRow("agy", "unparsed", "")}
	return rowList
end agyRows

-- Without the CLI, start the app's own server for a moment and ask it for the quota.
-- It signs in by itself and keeps its files in our cache folder, away from the app's data.
-- Never take the access token of a server that the app is running.
on agyAppRows(serverPath, nowE)
	set askServer to "use strict;
use JSON::PP qw(decode_json);
use HTTP::Tiny;
use POSIX qw(WNOHANG);
my ($server, $data, $rules) = @ARGV;
umask 0077;
mkdir $data;
open my $random, '<', '/dev/urandom' or die;
read($random, my $raw, 16) == 16 or die;
$ENV{ANTIGRAVITY_SERVER_CSRF_TOKEN} = unpack 'H*', $raw;
# The server's log can name the account. Unlink it before anything is written.
open my $out, '>', \"$data/server.log\" or die;
open my $log, '<', \"$data/server.log\" or die;
unlink \"$data/server.log\";
# The server exits when this process does, since only it holds the other end of stdin.
pipe(my $stdin, my $hold) or die;
my $pid = fork();
defined $pid or die;
if (!$pid) {
    open STDIN, '<&', $stdin or die;
    open STDOUT, '>&', $out or die;
    open STDERR, '>&', $out or die;
    # Signed out, the server must never open a browser window.
    exec '/usr/bin/sandbox-exec', '-p', $rules . '(deny process-exec (literal \"/usr/bin/open\"))(deny lsopen)',
        $server, qw(--standalone --exit_on_stdin_close --override_ide_name=antigravity --override_user_agent_name=antigravity
        --subclient_type=hub --http_server_port=0 --https_server_port=0 --app_data_dir=antigravity --disable_telemetry), \"--gemini_dir=$data\";
    exit 127;
}
close $stdin;
my ($text, $port) = ('');
for (1..500) {
    seek($log, 0, 1);
    while (sysread($log, my $chunk, 65536)) { $text .= $chunk }
    last if ($port) = $text =~ /listening on \\w+ port at (\\d+) for HTTP\\b(?!S)/i;
    last if waitpid($pid, WNOHANG);
    select undef, undef, undef, 0.02;
}
my $http = HTTP::Tiny->new(timeout=>15, proxy=>undef, http_proxy=>undef, https_proxy=>undef);
sub ask {
    my $r = $http->post(\"http://127.0.0.1:$port/exa.language_server_pb.LanguageServerService/$_[0]\", {content=>'{}',
        headers=>{'content-type'=>'application/json', 'x-codeium-csrf-token'=>$ENV{ANTIGRAVITY_SERVER_CSRF_TOKEN}}});
    return ($r->{success} ? eval { decode_json($r->{content}) } : undef, $r->{content} // '');
}
my ($result, $failed) = ('', 1);
if ($port) {
    my ($quota, $message) = ask('RetrieveUserQuotaSummary');
    my %group = (gemini=>'Gemini Models', '3p'=>'Claude and GPT models');
    my %window = ('5h'=>'Five Hour Limit Remaining', weekly=>'Weekly Limit Remaining');
    my $groups = eval { $quota->{response}{groups} } // [];
    for my $g (@$groups) {
        for my $b (@{$g->{buckets} // []}) {
            my ($who, $when) = ($b->{bucketId} // '') =~ /\\A(gemini|3p)-(5h|weekly)\\z/ or next;
            my $reset = $b->{resetTime} // '';
            # Protobuf JSON leaves out zero. A reset time shows that the bucket is in use.
            my $rest = $b->{remainingFraction} // (length $reset ? 0 : next);
            next unless $rest =~ /\\A[0-9.eE+-]+\\z/ && $reset =~ /\\A[0-9TZ:.+-]*\\z/;
            $result .= sprintf(\"%s\\t%s\\t%.4f%%\\t%s\\n\", $group{$who}, $window{$when}, 100*$rest, $reset);
        }
    }
    if ($result) {
        $failed = 0;
        my $plan = eval { (ask('GetUserStatus'))[0]{userStatus}{userTier}{name} } // '';
        $result .= \"Plan\\t$plan\\n\" if $plan =~ /\\A[A-Za-z0-9][A-Za-z0-9 ._()+-]{0,99}\\z/;
    } elsif ($message =~ /not logged in/i) {
        ($result, $failed) = ('signed_out', 0);
    }
}
close $hold;
kill 'TERM', $pid;
for (1..50) {
    last if waitpid($pid, WNOHANG);
    select undef, undef, undef, 0.02;
    kill 'KILL', $pid if $_ == 49;
}
exit 1 if $failed;
print $result;"
	try
		set outTxt to my runWithDeadline("exec /usr/bin/perl -e " & quoted form of askServer & " -- " & quoted form of serverPath & " " & quoted form of (my cacheDir() & "/antigravity") & " " & quoted form of my agySandbox(), AGY_APP_TIMEOUT)
	on error errMsg number errNum
		if errNum = 143 and errMsg contains "UsageBar collection deadline expired" then return {my errorRow("agy", "timeout", "")}
		return {my errorRow("agy", "read_failed", "")}
	end try
	if outTxt is "signed_out" then return {my errorRow("agy", "signed_out", "")}
	set rowList to my parseAgy(outTxt, nowE)
	if rowList is {} then return {my errorRow("agy", "unparsed", "")}
	set planLine to last paragraph of outTxt
	if planLine starts with ("Plan" & tab) then set item 1 of rowList to {|plan|:my validPlan(text 6 thru -1 of planLine)} & (item 1 of rowList)
	return rowList
end agyAppRows

-- ---------------------------------------------------------------- optional header accounting

-- {start epoch, seconds of the week to charge}. The charge is the quota used or the
-- time elapsed, whichever is larger, so running below pace lowers the multiple.
on accountingPeriod(rowList, agentName, nowE)
	repeat with r in rowList
		if |agent| of r is agentName and |label| of r is "7d" and |state| of r is not "error" and (agentName is not "Agy" or |group| of r is "agy Gemini") then
			set resetE to |reset| of r
			if resetE > nowE and resetE ≤ nowE + 604800 then
				set startE to resetE - 604800
				set charged to nowE - startE
				if (|used| of r) * 6048 > charged then set charged to (|used| of r) * 6048
				return {startE, charged}
			end if
		end if
	end repeat
	return {nowE - 604800, 604800}
end accountingPeriod

on validPlan(planName)
	if class of planName is not text then return ""
	set allowed to current application's NSPredicate's predicateWithFormat:"SELF MATCHES %@" argumentArray:{"[A-Za-z0-9][A-Za-z0-9 ._()+-]{0,99}"}
	if (allowed's evaluateWithObject:planName) as boolean then return planName
	return ""
end validPlan

on claudePlan()
	-- Filter inside the pipe. Never return the account, email or org to AppleScript.
	set filterPlan to "use JSON::PP;
my $r = decode_json(do { local $/; <STDIN> });
my ($sub, $tier) = map { lc($_ // '') } @$r{qw(subscriptionType planTier)};
my $name = $sub || $tier;
for ($tier, $sub) {
    if (/^(?:default[_ -])?(?:claude[_ -])?max[_ -]?(5|20)x$/ || ($sub eq 'max' && /^(5|20)x$/)) {
        $name = 'max ' . $1 . 'x';
        last;
    }
}
print $name if $name =~ /^[a-z0-9_ .-]{1,100}$/;"
	set claudeCmd to my claudeCommand(my nowEpoch())
	if claudeCmd is "" then return ""
	try
		return my runWithDeadline("set -o pipefail; " & PATH_PREFIX & claudeCmd & " auth status --json | /usr/bin/perl -e " & quoted form of filterPlan, 4)
	end try
	return ""
end claudePlan

-- Run under the fetch lock. Only remove the previous probe's known files.
on clearOldProbes(cdir)
	set cleanup to "alarm 2;
chdir $ARGV[0] or exit;
opendir my $dir, '.' or exit;
while (my $d = readdir $dir) {
    next unless $d =~ /\\Aagy\\.[A-Za-z0-9]{8}\\z/ && !-l $d && -d $d && -O _;
    next unless -d \"$d/empty\" && !-l \"$d/empty\";
    unlink \"$d/status\" if -f \"$d/status\" && !-l \"$d/status\";
    rmdir \"$d/empty\";
    rmdir $d;
}"
	try
		do shell script "/usr/bin/perl -e " & quoted form of cleanup & " -- " & quoted form of cdir
	end try
end clearOldProbes

-- Filter stdin before writing anything. Never send input to the private PTY.
on probeAgy(cdir)
	set filterPlan to "my $s = eval { decode_json(do {local $/; <STDIN>})->{plan_tier} };
exit unless defined $s && !ref($s) && encode_json([$s]) =~ /\\A\\[\"[A-Za-z0-9][A-Za-z0-9 ._()+-]{0,99}\"\\]\\z/;
umask 0077;
open my $out, '>', '../status' or die;
print {$out} $s;"
	set statusCommand to "/usr/bin/perl -MJSON::PP -e " & quoted form of filterPlan
	set probe to "log_user 0
proc stopProbe {} {
    global child spawn_id guard env
    if {[info exists child]} {
        catch {exec /bin/kill -KILL $child}
        catch {close}
        catch {wait}
        unset child
    }
    if {[info exists guard]} {
        catch {puts $guard done; close $guard}
    }
    catch {file delete -force -- $env(WORK)}
}
trap {stopProbe; exit 1} {SIGTERM SIGHUP SIGINT}
set plan {}
set failed [catch {
    set child [spawn -noecho agy --settings $env(OPTIONS)]
    # A private pipe closes on unexpected Expect death, including SIGKILL.
    set guard [open |[list /usr/bin/perl -e {
        use POSIX qw(setpgid);
        setpgid(0,0);
        my ($pid,$work) = @ARGV;
        exit if defined <STDIN>;
        kill 'KILL', $pid;
        unlink \"$work/status\";
        rmdir \"$work/empty\";
        rmdir $work;
    } -- $child $env(WORK)] w]
    set until [expr {[clock seconds]+13}]
    while {[clock seconds] < $until} {
        if {[catch {exec /bin/kill -0 $env(OWNER) $env(SUPERVISOR)}]} { break }
        set ended 0
        expect -timeout 1 {
            eof { set ended 1 }
            timeout {}
        }
        set fh [open ../status r]
        set plan [read $fh 101]
        close $fh
        if {$ended || $plan ne {}} { break }
    }
}]
stopProbe
if {!$failed} { puts $plan }"
	set wrapper to "set -e
umask 077
export OWNER=\"$3\" SUPERVISOR=\"$PPID\" WORK=\"$1\"
mkdir \"$WORK/empty\"
cd \"$WORK/empty\"
: > ../status
export OPTIONS=$(/usr/bin/perl -MCwd -MJSON::PP -e '
print encode_json({statusLine=>{type=>\"command\", command=>$ARGV[0], enabled=>JSON::PP::true},trustedWorkspaces=>[Cwd::getcwd()]})' -- \"$4\")
exec /usr/bin/expect -N -n -c \"$2\""
	set ownerPID to (current application's NSProcessInfo's processInfo()'s processIdentifier()) as integer
	set workPath to do shell script "/usr/bin/mktemp -d " & quoted form of (cdir & "/agy.XXXXXXXX")
	set planName to ""
	try
		set cmd to "export " & PATH_PREFIX & "; exec /usr/bin/sandbox-exec -p " & quoted form of my agySandbox() & " /bin/bash -c " & quoted form of wrapper & " sh " & quoted form of workPath & " " & quoted form of probe & " " & ownerPID & " " & quoted form of statusCommand
		set planName to my runWithDeadline(cmd, 15)
	end try
	current application's NSFileManager's defaultManager()'s removeItemAtPath:workPath |error|:(missing value)
	return my validPlan(planName)
end probeAgy

on agyPlan(cdir, nowE, allowProbe)
	set p to cdir & "/agy-plan"
	set planName to ""
	try
		set cached to paragraphs of (my readLimitedFile(p, 160))
		if (count of cached) is 2 then
			set planName to my validPlan(item 2 of cached)
			if planName is "" and item 2 of cached is not "" then error "invalid tier"
		else if (count of cached) > 2 then
			error "invalid tier record"
		end if
		set ageSecs to nowE - ((current application's NSString's stringWithString:(item 1 of cached))'s doubleValue() as real)
		if ageSecs ≥ 0 and ageSecs < 86400 then return planName
	end try
	if not allowProbe then return planName
	try
		set nextPlan to my probeAgy(cdir)
		if nextPlan is not "" then set planName to nextPlan
	end try
	try
		do shell script "umask 077; printf '%s\\n%s' " & my epochString(nowE) & " " & quoted form of planName & " > " & quoted form of (p & ".next") & " && mv -f " & quoted form of (p & ".next") & " " & quoted form of p
	end try
	return planName
end agyPlan

on planDetails(agentName, planName, priceOverride, chargedTime)
	set planName to my validPlan(planName)
	set monthly to -1
	if agentName is "Claude" then
		if planName is "pro" then set monthly to 20
		if planName is "max 5x" then set monthly to 100
		if planName is "max 20x" then set monthly to 200
	else if agentName is "Codex" then
		if planName is "plus" then set monthly to 20
		if planName is "prolite" then set monthly to 100
		if planName is "pro" then set monthly to 200
	else if agentName is "Agy" then
		if planName starts with "Google " and (count of planName) > 7 then set planName to text 8 thru -1 of planName
		if planName is "AI Plus" then set monthly to 4.99
		if planName is "AI Pro" then set monthly to 19.99
		if planName is "AI Ultra 5x" then set monthly to 99.99
		if planName is "AI Ultra 20x" then set monthly to 199.99
	end if
	if my isNumber(priceOverride) and priceOverride ≥ 0 then set monthly to priceOverride
	set subUSD to -1
	if monthly ≥ 0 then set subUSD to monthly * chargedTime / (365.25 / 12 * 86400)
	if agentName is "Codex" and planName is "prolite" then
		set planName to "Pro 100"
	else if planName is in {"plus", "pro", "max", "max 5x", "max 20x"} then
		set planName to ((current application's NSString's stringWithString:planName)'s capitalizedString()) as text
	end if
	return {|plan|:planName, |subscription_usd|:subUSD}
end planDetails

-- The menu's Cost analysis switch. When off, logs are not scanned and only plan names are added.
on costAnalysisOn(prefs)
	if costAnalysisOverride is not missing value then return costAnalysisOverride
	try
		set prefValue to prefs's objectForKey:"costAnalysis"
		if prefValue is not missing value then return (prefValue's boolValue()) as boolean
	end try
	return true
end costAnalysisOn

on addCosts(rowList, nowE, cdir, homePath)
	set prefs to missing value
	try
		set prefs to current application's NSUserDefaults's standardUserDefaults()'s persistentDomainForName:"local.usagebar.UsageBar"
	end try
	set analysisOn to my costAnalysisOn(prefs)
	set seenAgents to {}
	repeat with i from 1 to count of rowList
		set r to item i of rowList
		set ag to |agent| of r
		if ag is not in seenAgents and not (|absent| of r) then
			set end of seenAgents to ag
			try
				set {startE, charged} to my accountingPeriod(rowList, ag, nowE)
				set planName to my validPlan(|plan| of (r & {|plan|:""}))
				set priceOverride to missing value
				if prefs is not missing value then
					set priceValue to prefs's objectForKey:((my lowerText(ag)) & "MonthlyUSD")
					if priceValue is not missing value then set priceOverride to item 1 of ((current application's NSArray's arrayWithObject:priceValue) as list)
				end if
				set costs to {|api_usd|:-1, |lower_bound|:false, |calculating|:false}
				-- Leave headroom for publication before the UI's 60-second slow indicator.
				if ag is "Agy" and planName is "" and my cliExists("agy") then set planName to my agyPlan(cdir, nowE, (my nowEpoch()) - nowE < 29)
				if (my nowEpoch()) - nowE < 40 then
					if ag is "Claude" then set planName to my claudePlan()
					try
						if not analysisOn then error "off"
						set scan to my scanUsage(ag, homePath, cdir, startE, nowE, 8)
						if ag is "Codex" and planName is "" then set planName to my validPlan(|log_plan| of scan)
						set costs to {|api_usd|:|api_usd| of scan, |lower_bound|:|lower_bound| of scan, |calculating|:|calculating| of scan}
					end try
				else
					set |calculating| of costs to true
				end if
				set details to my planDetails(ag, planName, priceOverride, charged)
				if analysisOn then
					set item i of rowList to details & costs & {|period_start|:startE} & r
				else
					set item i of rowList to {|plan|:|plan| of details} & r
				end if
			end try
		end if
	end repeat
	return rowList
end addCosts

on epochString(epochValue)
	return (current application's NSNumber's numberWithDouble:epochValue)'s stringValue() as text
end epochString

on scanUsage(agentName, homePath, cdir, startE, nowE, budgetSecs)
	set scanner to "use strict;
use File::Find;
use Fcntl qw(O_RDONLY O_NONBLOCK O_NOFOLLOW);
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(decode_json encode_json);
use Time::Local qw(timegm);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
my ($agent, $home, $state, $start, $now, $budget) = @ARGV;
alarm 14;
umask 0077;
my $deadline = clock_gettime(CLOCK_MONOTONIC) + $budget;
my $claude = $agent eq 'Claude';
my $agy = $agent eq 'Agy';
# The Agy CLI and app share one quota but keep separate conversations.
my @roots = map { $home . $_ } $agy ? ('/.gemini/antigravity-cli/conversations', '/.gemini/antigravity/conversations') : $claude ? '/.claude/projects' : '/.codex/sessions';
my $since = int($now - 604800);
$since = int($start) if $start < $since;

# Standard USD per million, in the order input, write 5m, write 1h, read, output.
# Models with a long-prompt rate add the token threshold and the same five prices.
my %prices = (
    'claude-opus-5-6' => [4,5,8,.20,20], 'claude-opus-5-5' => [4,5,8,.20,20],
    'claude-sonnet-5-6' => [2,2.5,4,.10,10], 'claude-sonnet-5-5' => [2,2.5,4,.10,10],
    'claude-fable-5-2' => [8,10,16,.20,40],
    'claude-haiku-5-5' => [.10,.125,.20,.01,.50, 100000, .50,.625,1,.05,2.50],
    'gpt-6.3-astra' => [8,0,0,.40,40, 272000, 16,0,0,.80,60],
    'gpt-6.2-astra' => [8,0,0,.40,40, 272000, 16,0,0,.80,60],
    'gpt-6.2-sol' => [2,0,0,.10,10, 272000, 4,0,0,.20,15],
    'gpt-6.1-terra' => [1,0,0,.05,5, 272000, 2,0,0,.10,7.5],
    'gemini-4-neon' => [3,0,0,.15,15], 'gemini-4-carbon' => [4,0,0,.20,20],
    'gemini-4-hydrogen' => [1.5,0,0,.075,7.5], 'gemini-helium' => [1.5,0,0,.075,7.5],
    'gemini-4-helium' => [1.5,0,0,.075,7.5],
    'gpt-6-luna' => [.10,0,0,.01,.50, 272000, .20,0,0,.02,.75]
);
sub epoch {
    my ($s) = @_;
    return unless $s =~ /^(\\d{4})-(\\d\\d)-(\\d\\d)T(\\d\\d):(\\d\\d):(\\d\\d)(\\.\\d+)?(Z|([+-])(\\d\\d):?(\\d\\d))$/;
    my $offset = $8 eq 'Z' ? 0 : ($9 eq '-' ? -1 : 1) * ($10*3600 + $11*60);
    my $fraction = $7 // 0;
    return eval { timegm($6,$5,$4,$3,$2-1,$1) + $fraction - $offset };
}
sub counts {
    return map { defined && /^\\d+$/ ? 0+$_ : 0 } @_;
}
my $canonical = JSON::PP->new->utf8->canonical;
sub mark_incomplete {
    my ($f,$t) = @_;
    # With no event time, the last possible occurrence is the earlier of
    # first observation and the end of the file's modification second.
    $t //= $f->{mtime}+1 < $now ? $f->{mtime}+1 : $now;
    $f->{incomplete}{$t} = 1 if $t >= $since;
    return;
}
sub valid_counts {
    my ($u,@keys) = @_;
    return 0 unless ref($u) eq 'HASH';
    return !grep { !defined($u->{$_}) || ref($u->{$_}) || $u->{$_} !~ /\\A[0-9]+\\z/ } @keys;
}
my @usage_keys = $claude ? qw(input_tokens cache_creation_input_tokens cache_read_input_tokens output_tokens)
    : qw(input_tokens cached_input_tokens output_tokens);
my $plan_shape = qr/\\A[A-Za-z0-9][A-Za-z0-9_.-]{0,99}\\z/;
sub record_line {
    my ($f, $line) = @_;
    # Avoid decoding tool output, images and unrelated conversation records.
    if ($claude) {
        return unless $line =~ /\"type\"\\s*:\\s*\"assistant\"/ && index($line, '\"usage\"') >= 0;
    } else {
        return unless $line =~ /\"type\"\\s*:\\s*\"(?:turn_context|token_count)\"/;
    }
    my $event = eval { decode_json($line) };
    unless (ref($event) eq 'HASH') {
        my ($stamp) = $line =~ /\"timestamp\"\\s*:\\s*\"([^\"]+)\"/;
        $f->{model} = '?' if !$claude && $line =~ /\"type\"\\s*:\\s*\"turn_context\"/;
        return mark_incomplete($f, epoch($stamp));
    }
    my $t = epoch($event->{timestamp});
    my ($id, $model, @tokens);
    if ($claude) {
        return unless $event->{type} eq 'assistant';
        my $m = $event->{message};
        return mark_incomplete($f,$t) unless ref($m) eq 'HASH';
        $model = $m->{model};
        return if $model eq '<synthetic>';
        return mark_incomplete($f,$t) unless defined $t;
        return if $t < $since;
        my $u = $m->{usage};
        return mark_incomplete($f,$t) unless valid_counts($u,@usage_keys);
        my $creation = $u->{cache_creation};
        if (defined $creation && (ref($creation) ne 'HASH' || (exists $creation->{ephemeral_1h_input_tokens} && !valid_counts($creation,'ephemeral_1h_input_tokens')))) {
            mark_incomplete($f,$t);
        }
        $id = defined $m->{id} || defined $event->{requestId}
            ? sha256_hex(encode_json([$m->{id},$event->{requestId}])) : sha256_hex($line);
        my ($in,$write,$read,$out) = counts(@$u{@usage_keys});
        my ($hour) = counts(ref($u->{cache_creation}) eq 'HASH' ? $u->{cache_creation}{ephemeral_1h_input_tokens} : 0);
        $hour = $write if $hour > $write;
        @tokens = ($in,$write-$hour,$hour,$read,$out);
    } else {
        my $p = $event->{payload};
        return unless ref($p) eq 'HASH';
        if ($event->{type} eq 'turn_context') {
            $f->{model} = exists $prices{$p->{model}} ? $p->{model} : '?';
            return;
        }
        return unless $p->{type} eq 'token_count';
        if (defined $t && ref($p->{rate_limits}) eq 'HASH' && $p->{rate_limits}{plan_type} =~ $plan_shape && $t >= $f->{plan_time}) {
            @$f{qw(plan_time plan)} = ($t, $p->{rate_limits}{plan_type});
        }
        my $info = $p->{info};
        return unless defined $info; # quota-only updates
        return mark_incomplete($f,$t) unless defined $t && ref($info) eq 'HASH' && valid_counts($info->{last_token_usage},@usage_keys);
        my $total = $info->{total_token_usage};
        my $digest = defined $total ? sha256_hex($canonical->encode([$total])) : '';
        return if $digest && $digest eq $f->{previous};
        $f->{previous} = $digest;
        return if $t < $since;
        # At 100% of a window, further requests are billed to purchased credits.
        my $limits = $p->{rate_limits};
        if (ref($limits) eq 'HASH' && ref($limits->{credits}) eq 'HASH' && ($limits->{credits}{has_credits} || $limits->{credits}{unlimited})) {
            return if grep { ref($_) eq 'HASH' && defined $_->{used_percent} && $_->{used_percent} >= 100 } @$limits{qw(primary secondary)};
        }
        my $u = $info->{last_token_usage};
        $id = sha256_hex($canonical->encode([$t,$digest,$u]));
        $model = $f->{model};
        my ($in,$read,$out) = counts(@$u{@usage_keys});
        return mark_incomplete($f,$t) if $read > $in;
        @tokens = ($in-$read,0,0,$read,$out);
    }
    $model = '?' unless exists $prices{$model};
    push @{$f->{events}}, join(' ', $t, $id, $model, @tokens);
}

# Decode only selected protobuf envelopes. Unknown wire types fail closed.
sub varint {
    my ($s,$pos) = @_;
    my $n = 0;
    for (my $shift=0; $shift<70; $shift+=7) {
        die if $$pos >= length $$s;
        my $b = ord substr($$s,$$pos,1);
        ++$$pos;
        $n |= ($b & 127) << $shift;
        return $n if $b < 128;
    }
    die;
}
sub fields {
    my ($s, @keep) = @_;
    my %want = map { $_=>1 } @keep;
    my ($pos,%h) = (0);
    while ($pos < length $s) {
        my $tag = varint(\\$s,\\$pos);
        my ($id,$wire) = ($tag>>3,$tag&7);
        die unless $id;
        if (!$wire) {
            my $n = varint(\\$s,\\$pos);
            $h{$id} = $n if $want{$id};
        } else {
            my $len = $wire==2 ? varint(\\$s,\\$pos) : $wire==1 ? 8 : $wire==5 ? 4 : die;
            die if $len > length($s)-$pos;
            $h{$id} = substr($s,$pos,$len) if $want{$id};
            $pos += $len;
        }
    }
    return \\%h;
}
# Agy's Claude / GPT group has its own quota. Agy accounting covers Gemini only.
my $other_quota = qr/^(?:claude|gpt)-/;
sub scan_db {
    my ($path,$f) = @_;
    require DBI;
    my $uri = $path;
    $uri =~ s/([^A-Za-z0-9_.\\/-])/sprintf('%%%02X',ord $1)/ge;
    # READONLY | URI. With a WAL, SQLite reads a transaction snapshot using
    # the writer's shared index. The OS sandbox also denies sidecar writes.
    my $options = -s \"$path-wal\" ? 'mode=ro' : 'mode=ro&immutable=1';
    my $db = DBI->connect(\"dbi:SQLite:dbname=file:$uri?$options\",'','',
        {sqlite_open_flags=>65, RaiseError=>1, PrintError=>0, AutoCommit=>0, sqlite_use_immediate_transaction=>0});
    $db->sqlite_busy_timeout(100);
    my %timestamps;
    my $steps = $db->prepare('SELECT metadata FROM steps WHERE metadata IS NOT NULL ORDER BY idx');
    $steps->execute;
    while (my ($raw) = $steps->fetchrow_array) {
        my $step = fields($raw,1,7,9);
        next unless $step->{9};
        my $stamp = fields($step->{7} // $step->{1},1,2);
        next unless $stamp->{1};
        push @{$timestamps{$step->{9}}}, $stamp->{1}+($stamp->{2}//0)/1e9;
    }
    my $calls = $db->prepare('SELECT idx,data FROM gen_metadata ORDER BY idx');
    $calls->execute;
    while (my ($idx,$raw) = $calls->fetchrow_array) {
        my $call = fields(fields($raw,1)->{1},4,19);
        # 1.17.2 duplicates 1.4. Output already includes thinking.
        my $u = fields($call->{4},2,3,4,5);
        my ($in,$out,$unknown,$read) = counts(@$u{2,3,4,5});
        next unless $in+$out+$unknown+$read;
        my $t = shift @{$timestamps{$call->{4}}};
        my $model = $call->{19} // '';
        next if $model =~ $other_quota; # After the shift, so later calls keep their own times.
        if (!$t) { $f->{model} = '?'; next }
        next if $t < $since;
        $model = '?' unless exists $prices{$model};
        my $id = sha256_hex($path,':',$idx);
        push @{$f->{events}}, join(' ', $t,$id,$model,$in,0,0,$read,$out);
        push @{$f->{events}}, join(' ', $t,$id.'u','?',0,0,0,0,0) if $unknown;
    }
    $db->rollback;
    $db->disconnect;
}

# A checksummed snapshot of file cursors and token counts. Never persist raw lines.
my @fields = qw(device inode size mtime offset anchor model previous plan_time plan incomplete);
sub restore {
    sysopen(my $fh, $state, O_RDONLY | O_NONBLOCK | O_NOFOLLOW) or return ();
    return () unless -f $fh;
    my $check = <$fh>;
    my $body = do { local $/; <$fh> };
    return () unless $check eq sha256_hex($body).\"\\n\";
    my ($coverage, @rows) = split /\\n/, $body;
    return () if $coverage > $since;
    my (%saved, $f);
    for (@rows) {
        if (/^F\\t/) {
            my (undef,$path,@values) = split /\\t/, $_, -1;
            return () unless @values == @fields; # Rebuild cursors predating incomplete markers.
            $f = $saved{$path} = {events=>[]};
            @$f{@fields} = @values;
            unless ($agent eq 'Codex' && $f->{plan} =~ $plan_shape) {
                @$f{qw(plan_time plan)} = (0,'');
            }
            my @bad = split /,/, $f->{incomplete};
            $f->{incomplete} = {map { $_=>1 } grep { $_ >= $since } @bad};
        } elsif ($_ >= $since) {
            next if $agy && (split)[2] =~ $other_quota; # Saved before these were left out.
            push @{$f->{events}}, $_;
        }
    }
    return %saved;
}
sub anchor {
    my ($fh,$offset) = @_;
    my $len = $offset < 4096 ? $offset : 4096;
    my $sample = '';
    for my $at (0, $offset-$len) {
        seek($fh,$at,0) or die;
        read($fh,my $chunk,$len) == $len or die;
        $sample .= $chunk;
    }
    return sha256_hex($sample);
}

my %files = restore();
my (%paths, %seen, $incomplete, $lower);
for my $root (grep { -d } @roots) {
    local $SIG{__WARN__} = sub { $lower = 1 };
    find({no_chdir=>1, wanted=>sub {
        if ($agy) {
            return unless m{^\\Q$root\\E/[^/]+\\.db\\z} && !-l $_ && -f _;
            return if (stat _)[9] < $since && ((stat \"$_-wal\")[9] // 0) < $since;
            return if $seen{substr($_, length $root)}++; # The same conversation in both.
            $paths{unpack('H*', $_)} = $_;
            return;
        }
        return unless /\\.jsonl\\z/ && ($claude || m{^\\Q$root\\E/[^/]+/[^/]+/[^/]+/rollout-[^/]*\\.jsonl\\z});
        return if -l $_ || !-f _ || (stat _)[9] < $since;
        $paths{unpack('H*', $_)} = $_;
    }}, $root);
}
# Usage already counted stays counted if its log is deleted. restore() has
# dropped expired events, so such entries disappear once nothing is left.
for my $key (keys %files) {
    my $f = $files{$key};
    # An Agy conversation now read from the other folder must not count again.
    delete $files{$key}, next if $agy && !exists $paths{$key} && pack('H*', $key) =~ m{(/[^/]+)\\z} && $seen{$1};
    delete $files{$key} unless exists $paths{$key} || @{$f->{events}} || %{$f->{incomplete}};
}
for my $key (sort keys %paths) {
    if (clock_gettime(CLOCK_MONOTONIC) >= $deadline) { $incomplete = 1; last }
    my $fh;
    unless (sysopen($fh, $paths{$key}, O_RDONLY | O_NONBLOCK | O_NOFOLLOW) && -f $fh) {
        delete $files{$key};
        $lower = 1;
        next;
    }
    my ($dev,$ino,$size,$mtime) = (stat $fh)[0,1,7,9];
    my $f = $files{$key};
    if ($agy) {
        my $path = $paths{$key};
        my $signature = sha256_hex(join(':', (Time::HiRes::stat($fh))[0,1,7,9,10]));
        next if $f && $f->{anchor} eq $signature && !-s \"$path-wal\";
        $f = {anchor=>(-s \"$path-wal\" ? '' : $signature), events=>[]};
        if (eval { scan_db($path,$f); 1 }) {
            $files{$key} = $f;
        } else {
            delete $files{$key};
            $lower = 1;
        }
        next;
    }
    if (!$f || $dev != $f->{device} || $ino != $f->{inode} || $size < $f->{size}
        || ($size == $f->{size} && $mtime != $f->{mtime})
        || anchor($fh,$f->{offset}) ne $f->{anchor}) {
        $f = $files{$key} = {offset=>0, model=>'?', previous=>'', plan_time=>0, plan=>'', events=>[]};
    } elsif ($f->{offset} == $size) {
        $f->{mtime} = $mtime;
        next; # Fully read, and the anchor above still matches.
    }
    @$f{qw(device inode size mtime)} = ($dev,$ino,$size,$mtime);
    seek($fh,$f->{offset},0) or die;
    while ($f->{offset} < $size && defined(my $line = <$fh>)) {
        last unless $line =~ /\\n\\z/;
        record_line($f,$line);
        $f->{offset} += length $line;
        if (clock_gettime(CLOCK_MONOTONIC) >= $deadline) { $incomplete = 1; last }
    }
    $f->{anchor} = anchor($fh,$f->{offset});
    last if $incomplete;
}

my $body = \"$since\\n\";
my ($plan,$latest,%unique) = ('',0);
for my $key (sort keys %files) {
    my $f = $files{$key};
    my @bad = keys %{$f->{incomplete} // {}};
    $lower = 1 if grep { $_ >= $start && $_ <= $now } @bad;
    $f->{incomplete} = join(',',sort @bad);
    $body .= join(\"\\t\",'F',$key,@$f{@fields}).\"\\n\";
    $lower = 1 if $agy && $f->{model} eq '?';
    if ($f->{plan_time} > $latest) { ($plan,$latest) = @$f{qw(plan plan_time)} }
    for (@{$f->{events}}) {
        $body .= \"$_\\n\";
        next if $incomplete;
        my ($t,$id,$model,@n) = split;
        next if $t < $start || $t > $now;
        # Prefer the latest Claude update across files, last line on a tie.
        next if exists $unique{$id} && $unique{$id}[0] > $t;
        $unique{$id} = [$t,$model,@n];
    }
}
my $tmp = \"$state.next\";
unlink $tmp;
open my $out, '>', $tmp or die;
print {$out} sha256_hex($body), \"\\n\", $body or die;
close $out or die;
rename $tmp,$state or die;

my $sum = 0;
for my $event (values %unique) {
    my (undef,$model,@n) = @$event;
    my $p = $prices{$model};
    unless ($p) { $lower = 1; next }
    my $prompt = $n[0]+$n[1]+$n[2]+$n[3];
    my $base = @$p > 5 && $prompt > $p->[5] ? 6 : 0;
    $sum += $n[$_] * $p->[$base+$_] for 0..4;
}
print encode_json({api_usd=>($incomplete ? -1 : $sum/1e6), log_plan=>$plan,
    lower_bound=>($lower ? JSON::PP::true : JSON::PP::false),
    calculating=>($incomplete ? JSON::PP::true : JSON::PP::false)});"
	set stateDir to cdir
	-- pwd -P preserves the physical /private/var path required by sandbox-exec.
	if agentName is "Agy" then set stateDir to do shell script "cd " & quoted form of cdir & " && pwd -P"
	set statePath to stateDir & "/" & agentName & "-tokens-v1"
	if agentName is "Codex" then set statePath to stateDir & "/Codex-tokens-v2" -- v2 leaves out credit-billed requests
	set cmd to "/usr/bin/perl -e " & quoted form of scanner & " -- " & quoted form of agentName & " " & quoted form of homePath & " " & quoted form of statePath & " " & my epochString(startE) & " " & my epochString(nowE) & " " & (budgetSecs as integer)
	if agentName is "Agy" then
		set profile to "(version 1)(allow default)(deny file-write*)(allow file-write* (literal (param \"STATE\")) (literal (param \"NEXT\")))"
		set cmd to "/usr/bin/sandbox-exec -D " & quoted form of ("STATE=" & statePath) & " -D " & quoted form of ("NEXT=" & statePath & ".next") & " -p " & quoted form of profile & " " & cmd
	end if
	set scanText to do shell script cmd
	return my parseJSON(scanText)
end scanUsage

-- ---------------------------------------------------------------- output

on publishRows(cdir, ownerToken, rowList, nowE)
	set payload to {|updated|:nowE, |rows|:rowList}
	set d to current application's NSJSONSerialization's dataWithJSONObject:payload options:1 |error|:(missing value)
	if d is missing value then error "could not encode usage JSON"
	set jsonText to current application's NSString's alloc()'s initWithData:d encoding:(current application's NSUTF8StringEncoding)
	return my finishLock(cdir, ownerToken, jsonText as text)
end publishRows
