use AppleScript version "2.4"
use framework "Foundation"
use scripting additions

-- UsageFetch: collects Claude / Codex / agy quota into ~/Library/Caches/UsageBar/usage.json.
-- Read-only. Run in the background by UsageBar: osascript fetch.scpt
-- Sources: Claude snapshot JSON, codex app-server account/rateLimits/read (log fallback), agy -p /usage.

property WARN_FLOOR : 15
property CRIT_FLOOR : 5
property CODEX_TIMEOUT : 20 -- the feeder holds stdin open for 8 s; leave room for app-server to exit
property AGY_TIMEOUT : 60
property PATH_PREFIX : "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH "

on run argv
	set cdir to my cacheDir()
	set ownerToken to my takeLock(cdir)
	if ownerToken is missing value then return "busy"
	try
		set nowE to my nowEpoch()
		set rowList to my collectRows(nowE)
		my writeJSON(cdir & "/usage.json", rowList, nowE)
	on error errMsg
		my releaseLock(cdir, ownerToken)
		error errMsg
	end try
	my releaseLock(cdir, ownerToken)
	return "ok"
end run

on collectRows(nowE)
	try
		set claudeList to my claudeRows(my claudeSnapshotPath(), nowE)
	on error
		set claudeList to {my errorRow("Claude", "read_failed", "")}
	end try
	try
		set codexList to my codexRows(nowE, true)
	on error
		set codexList to {my errorRow("Codex", "read_failed", "")}
	end try
	try
		set agyList to my agyRows(nowE)
	on error
		set agyList to {my errorRow("agy", "read_failed", "")}
	end try
	return claudeList & codexList & agyList
end collectRows

-- ---------------------------------------------------------------- basics

on cacheDir()
	set p to (POSIX path of (path to home folder)) & "Library/Caches/UsageBar"
	current application's NSFileManager's defaultManager()'s createDirectoryAtPath:p withIntermediateDirectories:true attributes:(missing value) |error|:(missing value)
	return p
end cacheDir

on claudeSnapshotPath()
	return (POSIX path of (path to home folder)) & ".cache/claude-usage/rate_limits.json"
end claudeSnapshotPath

on nowEpoch()
	return (current application's NSDate's |date|()'s timeIntervalSince1970()) as real
end nowEpoch

on takeLock(cdir)
	set ownerToken to (current application's NSUUID's UUID()'s UUIDString()) as text
	set lockPath to quoted form of (cdir & "/fetch.lock")
	-- The persistent guard serializes stale recovery, acquisition and release.
	set cmd to "if [ -e \"$1\" ] || [ -L \"$1\" ]; then
	stamp=$(stat -f %m \"$1\") && now=$(date +%s) || exit 1
	[ \"$((now - stamp))\" -gt 180 ] || exit 1
	rm -rf \"$1\" || exit 1
fi
mkdir \"$1\" || exit 1
if ! printf '%s\\n' \"$2\" > \"$1/owner\"; then
	rm -rf \"$1\"
	exit 1
fi"
	try
		do shell script "/usr/bin/lockf -ks -t 2 " & lockPath & ".guard /bin/sh -c " & quoted form of cmd & " sh " & lockPath & " " & quoted form of ownerToken
		return ownerToken
	on error
		return missing value
	end try
end takeLock

on releaseLock(cdir, ownerToken)
	set lockPath to quoted form of (cdir & "/fetch.lock")
	set cmd to "if [ -f \"$1/owner\" ] && [ \"$(cat \"$1/owner\")\" = \"$2\" ]; then rm -rf \"$1\"; fi"
	try
		do shell script "/usr/bin/lockf -ks -t 2 " & lockPath & ".guard /bin/sh -c " & quoted form of cmd & " sh " & lockPath & " " & quoted form of ownerToken
	end try
end releaseLock

on parseJSON(txt)
	set d to (current application's NSString's stringWithString:txt)'s dataUsingEncoding:(current application's NSUTF8StringEncoding)
	set obj to current application's NSJSONSerialization's JSONObjectWithData:d options:0 |error|:(missing value)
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

on readFile(p)
	set s to current application's NSString's stringWithContentsOfFile:p encoding:(current application's NSUTF8StringEncoding) |error|:(missing value)
	if s is missing value then return missing value
	return s as text
end readFile

on isoToEpoch(s)
	if s is missing value or s is "" then return missing value
	set f to current application's NSISO8601DateFormatter's alloc()'s init()
	set d to f's dateFromString:s
	if d is missing value then
		f's setFormatOptions:((current application's NSISO8601DateFormatWithInternetDateTime) + (current application's NSISO8601DateFormatWithFractionalSeconds))
		set d to f's dateFromString:s
	end if
	if d is missing value then return missing value
	return (d's timeIntervalSince1970()) as real
end isoToEpoch

on trimText(s)
	return ((current application's NSString's stringWithString:s)'s stringByTrimmingCharactersInSet:(current application's NSCharacterSet's whitespaceAndNewlineCharacterSet())) as text
end trimText

on lowerText(s)
	return ((current application's NSString's stringWithString:s)'s lowercaseString()) as text
end lowerText

on splitText(s, delim)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to delim
	set parts to text items of s
	set AppleScript's text item delimiters to oldTID
	return parts
end splitText

-- ---------------------------------------------------------------- row model

on windowLabel(mins)
	if mins is missing value then return "?"
	set mins to mins as integer
	if mins = 300 then return "5h"
	if mins = 10080 then return "7d"
	if mins mod 1440 = 0 then return ((mins div 1440) as text) & "d"
	if mins mod 60 = 0 then return ((mins div 60) as text) & "h"
	return (mins as text) & "m"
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
		set snapshotAge to nowE - captured
		if snapshotAge < 0 then set snapshotAge to 0
	end if
	set g to my groupUI(grp)
	if resetE is missing value then
		set resetOut to 0
	else
		set resetOut to resetE
	end if
	return {|group|:grp, |agent|:item 1 of g, |key|:item 2 of g, |sub|:item 3 of g, |label|:lbl, |used|:used, |remaining|:rem, |pace|:pc, |state|:sv, |reset|:resetOut, |reset_expired|:resetExpired, |age|:snapshotAge, |error|:"", |error_detail|:"", |absent|:false}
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

-- Use a process group for the command and its pipeline. The foreground watcher
-- reads the exit status over a control pipe, so the shell always reaps it.
-- Once the deadline expires, exit 143 even if KILL was required.
on runWithDeadline(cmd, timeoutSec)
	set supervisor to "{
	set -m
	/bin/bash -c \"$1\" </dev/null >&3 3>&- &
	child=$!
	set +m
	printf '%s\\n' \"$child\"
	wait \"$child\" 2>/dev/null
	printf '%s\\n' \"$?\"
} | {
	IFS= read -r child || exit 1
	if IFS= read -r -t \"$2\" status; then exit \"$status\"; fi
	kill -TERM -- \"-$child\" 2>/dev/null
	i=0
	while [ \"$i\" -lt 20 ] && kill -0 -- \"-$child\" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
	kill -0 -- \"-$child\" 2>/dev/null && kill -KILL -- \"-$child\" 2>/dev/null
	exit 143
} 3>&-"
	return do shell script "/bin/bash -c " & quoted form of supervisor & " bash " & quoted form of cmd & " " & timeoutSec & " 3>&1"
end runWithDeadline

-- ---------------------------------------------------------------- Claude

on claudeRows(snapPath, nowE)
	if not (my cliExists("claude")) then return {my absentRow("Claude")}
	set raw to my readFile(snapPath)
	if raw is missing value then return {my errorRow("Claude", "no_snapshot", "")}
	set snap to my parseJSON(raw)
	set rowList to {}
	try
		set captured to |captured_at| of snap
		set lims to |rate_limits| of snap
	on error
		return {my errorRow("Claude", "unreadable_snapshot", "")}
	end try
	repeat with pair in {{"five_hour", "5h"}, {"seven_day", "7d"}}
		set win to my dictValue(lims, item 1 of pair)
		if win is not missing value then
			set used to my dictValue(win, "used_percentage")
			set end of rowList to my makeRow("Claude", item 2 of pair, used, my dictValue(win, "resets_at"), captured, nowE)
		end if
	end repeat
	if rowList is {} then return {my errorRow("Claude", "no_data", "")}
	return rowList
end claudeRows

-- ---------------------------------------------------------------- Codex

on codexLive()
	set r1 to "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"usagebar\",\"version\":\"0.1\"}}}"
	set r2 to "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"params\":{}}"
	set r3 to "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}"
	set cmd to "cd " & quoted form of my cacheDir() & " && (printf '%s\\n' " & quoted form of r1 & " " & quoted form of r2 & " " & quoted form of r3 & "; sleep 8) | " & PATH_PREFIX & "codex app-server 2>/dev/null | grep -m1 -E '\"id\"[[:space:]]*:[[:space:]]*2[[:space:]]*[,}]'"
	try
		set outTxt to my runWithDeadline(cmd, CODEX_TIMEOUT)
	on error
		return missing value
	end try
	if outTxt is "" then return missing value
	set msg to my parseJSON(outTxt)
	try
		return |rateLimits| of |result| of msg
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
			if windowMins is missing value or my isNumber(windowMins) then
				set end of rowList to my makeRow("Codex", my windowLabel(windowMins), used, my dictValue(win, resetKey), captured, nowE)
			else
				set end of rowList to my errorRow("Codex", "read_failed", "invalid_window")
			end if
		end if
	end repeat
	return my sortByWindow(rowList)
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

-- newest token_count event among the 5 most recently written rollout logs
on codexFromLogs(nowE)
	set cmd to "for f in $(ls -t \"$HOME\"/.codex/sessions/*/*/*/rollout-*.jsonl 2>/dev/null | head -5); do tail -c 2000000 \"$f\" | grep '\"token_count\"' | grep '\"rate_limits\"' | tail -1; done; true"
	try
		set outTxt to do shell script cmd
	on error
		return {}
	end try
	set bestTs to ""
	set bestLims to missing value
	repeat with ln in paragraphs of outTxt
		set ev to my parseJSON(contents of ln)
		try
			set ts to |timestamp| of ev
			set lims to |rate_limits| of |payload| of ev
			if ts > bestTs then
				set bestTs to ts
				set bestLims to lims
			end if
		end try
	end repeat
	if bestLims is missing value then return {}
	return my codexWindowRows(bestLims, "used_percent", "window_minutes", "resets_at", my isoToEpoch(bestTs), nowE)
end codexFromLogs

on codexRows(nowE, live)
	if not (my cliExists("codex")) then return {my absentRow("Codex")}
	if live then
		set lims to my codexLive()
		if lims is not missing value then
			set rowList to my codexRowsFromLimits(lims, nowE)
			if rowList is not {} then return rowList
		end if
	end if
	set rowList to my codexFromLogs(nowE)
	if rowList is {} then return {my errorRow("Codex", "no_data", "")}
	return rowList
end codexRows

-- ---------------------------------------------------------------- agy

on parseAgy(txt, nowE)
	set slots to {missing value, missing value, missing value, missing value}
	repeat with ln in paragraphs of txt
		set cols to my splitText(contents of ln, tab)
		if (count of cols) ≥ 3 then
			set grpName to my lowerText(my trimText(item 1 of cols))
			set winName to my lowerText(my trimText(item 2 of cols))
			set pctTxt to my trimText(item 3 of cols)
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
			if baseIdx > 0 and offIdx ≥ 0 and pctTxt ends with "%" then
				try
					set remainingPct to (text 1 thru -2 of pctTxt) as real
					set resetE to missing value
					if (count of cols) ≥ 4 then set resetE to my isoToEpoch(my trimText(item 4 of cols))
					set item (baseIdx + offIdx) of slots to my makeRow(grp, lbl, 100 - remainingPct, resetE, nowE, nowE)
				end try
			end if
		end if
	end repeat
	set rowList to {}
	repeat with s in slots
		if contents of s is not missing value then set end of rowList to contents of s
	end repeat
	return rowList
end parseAgy

on agyRows(nowE)
	if not (my cliExists("agy")) then return {my absentRow("agy")}
	set cmd to "cd " & quoted form of my cacheDir() & " && " & PATH_PREFIX & "exec agy -p /usage"
	try
		set outTxt to my runWithDeadline(cmd, AGY_TIMEOUT)
	on error number errNum
		if errNum = 143 then return {my errorRow("agy", "timeout", "")}
		if errNum = 127 then return {my absentRow("agy")}
		return {my errorRow("agy", "cli_error", errNum as text)}
	end try
	set rowList to my parseAgy(outTxt, nowE)
	if rowList is {} then return {my errorRow("agy", "unparsed", "")}
	return rowList
end agyRows

-- ---------------------------------------------------------------- output

on writeJSON(outPath, rowList, nowE)
	set payload to {|updated|:nowE, |rows|:rowList}
	set d to current application's NSJSONSerialization's dataWithJSONObject:payload options:1 |error|:(missing value)
	if d is missing value then error "could not encode usage JSON"
	d's writeToFile:outPath atomically:true
end writeJSON
