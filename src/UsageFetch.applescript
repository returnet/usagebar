use AppleScript version "2.4"
use framework "Foundation"
use scripting additions

-- UsageFetch: collects Claude / Codex / agy quota into ~/Library/Caches/UsageBar/usage.json.
-- Read-only. Run in the background by UsageBar: osascript fetch.scpt
-- Sources: Claude snapshot JSON, codex app-server account/rateLimits/read (log fallback), agy -p /usage.

property WARN_FLOOR : 15
property CRIT_FLOOR : 5
property CODEX_TIMEOUT : 20
property AGY_TIMEOUT : 60
property PATH_PREFIX : "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH "

on run argv
	set cdir to my cacheDir()
	set ownerToken to my takeLock(cdir)
	if ownerToken is missing value then return "busy"
	try
		set nowE to my nowEpoch()
		set rowList to my collectRows(nowE)
		return my publishRows(cdir, ownerToken, rowList, nowE)
	on error errMsg number errNum
		my releaseLock(cdir, ownerToken)
		error errMsg number errNum
	end try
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
	set p to (current application's NSHomeDirectory() as text) & "/Library/Caches/UsageBar"
	set created to current application's NSFileManager's defaultManager()'s createDirectoryAtPath:p withIntermediateDirectories:true attributes:(missing value) |error|:(missing value)
	if not created then error "could not create cache directory " & p
	return p
end cacheDir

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
	set reader to "use strict;
use Fcntl qw(O_RDONLY O_NONBLOCK);
use Errno qw(ENOENT);
use Encode qw(decode FB_CROAK LEAVE_SRC);
alarm 5;
sysopen(my $fh, $ARGV[0], O_RDONLY | O_NONBLOCK) or exit($! == ENOENT ? 66 : 74);
my $limit = 1048576;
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
		return do shell script "/usr/bin/perl -e " & quoted form of reader & " -- " & quoted form of p without altering line endings
	on error errMsg number errNum
		if errNum = 66 then return missing value
		error errMsg number errNum
	end try
end readFile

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

-- The deadline covers stdout EOF and child exit. RPC stdin stays open until a
-- complete reply to request 2, server exit or expiry.
on runWithDeadline(cmd, timeoutSec)
	return my runSupervised(cmd, timeoutSec, "")
end runWithDeadline

on runSupervised(cmd, timeoutSec, rpcRequests)
	set supervisor to "use strict;
use warnings;
use POSIX qw(setpgid WNOHANG);
use IO::Handle;
use JSON::PP qw(decode_json encode_json);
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
        my $msg = eval { decode_json($line) };
        next unless ref($msg) eq 'HASH' && exists $msg->{id} && encode_json([$msg->{id}]) eq '[2]';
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
	return do shell script "/usr/bin/perl -e " & quoted form of supervisor & " -- " & quoted form of cmd & " " & (timeoutSec as integer) & " " & quoted form of rpcRequests
end runSupervised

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

-- ---------------------------------------------------------------- Codex

on codexLive()
	set r1 to "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"usagebar\",\"version\":\"0.1\"}}}"
	set r2 to "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"params\":{}}"
	set r3 to "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}"
	set cmd to "cd " & quoted form of my cacheDir() & " && " & PATH_PREFIX & "exec codex app-server"
	try
		set outTxt to my runSupervised(cmd, CODEX_TIMEOUT, r1 & linefeed & r2 & linefeed & r3 & linefeed)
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
	if not (my cliExists("codex")) then return {my absentRow("Codex")}
	set liveRows to {}
	if live then
		set lims to my codexLive()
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
		set cols to my splitText(contents of ln, tab)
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

on agyRows(nowE)
	if not (my cliExists("agy")) then return {my absentRow("agy")}
	set cmd to "cd " & quoted form of my cacheDir() & " && " & PATH_PREFIX & "exec agy -p /usage"
	try
		set outTxt to my runWithDeadline(cmd, AGY_TIMEOUT)
	on error errMsg number errNum
		if errNum = 143 and errMsg contains "UsageBar collection deadline expired" then return {my errorRow("agy", "timeout", "")}
		if errNum = 127 and not my cliExists("agy") then return {my absentRow("agy")}
		return {my errorRow("agy", "cli_error", errNum as text)}
	end try
	set rowList to my parseAgy(outTxt, nowE)
	if rowList is {} then return {my errorRow("agy", "unparsed", "")}
	return rowList
end agyRows

-- ---------------------------------------------------------------- output

on publishRows(cdir, ownerToken, rowList, nowE)
	set payload to {|updated|:nowE, |rows|:rowList}
	set d to current application's NSJSONSerialization's dataWithJSONObject:payload options:1 |error|:(missing value)
	if d is missing value then error "could not encode usage JSON"
	set jsonText to current application's NSString's alloc()'s initWithData:d encoding:(current application's NSUTF8StringEncoding)
	return my finishLock(cdir, ownerToken, jsonText as text)
end publishRows
