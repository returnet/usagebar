use AppleScript version "2.4"
use framework "Foundation"
use framework "AppKit"
use framework "CoreGraphics"
use scripting additions

-- UsageBar (direction A: number first).
-- Menu bar: one of four icon styles (vertical bars, horizontal bars, lowest %, selected agent %).
-- Dropdown: hero (lowest limit, or the selected agent's widest window), then per-agent rows:
-- % gutter, label/reset, bar with pace tick.
-- Data: Contents/Resources/fetch.scpt (UsageFetch.applescript) -> ~/Library/Caches/UsageBar/usage.json

property statusItem : missing value
property theMenu : missing value
property usageRows : {} -- rows of installed agents only
property absentAgents : {} -- agents whose CLI is not installed (hidden, greyed out in options)
property updatedEpoch : 0
property lastCacheData : missing value
property cacheReadFailed : false
property CACHE_BYTE_LIMIT : 1048576
property MAX_EPOCH : 253402300799 -- end of year 9999
property ageLabels : {}
property nextMultipleReset : 0
property resetLabels : {}
property footerItem : missing value
property tickSeconds : 10
property RESTART_AFTER : 604800 -- start afresh after running this long
property launchedEpoch : 0
property restarted : false -- a new copy is running and this one is on its way out
property REFRESH_INTERVAL : 300 -- background refresh while nobody is looking
property OPEN_COOLDOWN : 60 -- opening the menu fetches at once, at most this often
property FETCH_TIMEOUT : 60 -- switch the footer to a delay message after this
property REFRESH_SCALES : {0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.25, 1.5, 1.75, 2.0} -- slider notches, applied to both intervals
property DEFAULT_STEP : 5 -- the notch for 1.0, counted from 0
property STALE_AFTER : 600 -- at least two background intervals (staleLimit)
property lastFetchStart : missing value -- monotonic time of the last launch attempt
property fetchTask : missing value
property fetchInFlight : false
property fetchIssue : ""
property displayAsleep : false
property screensaverOn : false
property screenLocked : false
property sessionInactive : false
property menuOpen : false
property openTimer : missing value
property settingsMenu : missing value
property settingsOpen : false
property builtState : missing value -- what the built menu depends on besides time (menuState); missing value: build again
property rebuildWanted : false -- a rebuild would close the open Settings submenu or end a drag, so it waits
property AGENTS : {"Claude", "Codex", "Agy"}
property allRows : {} -- cached rows of installed agents, including those switched off
property DRAG_HOLD : 1.2 -- press an agent's panel this long to move it
property agentSections : {} -- {agent, menu item} for each panel, top to bottom
property dragTimer : missing value
property pointerDown : false
property pressedAgent : "" -- the panel under a press that has not become a drag
property pressStart : 0
property draggedAgent : ""
property dragWindow : missing value -- see-through copy of the dragged panel, under the pointer
property dragGrab : {0, 0} -- from the copy's bottom left corner to the pointer
property ICON_STYLES : {"vbars", "hbars", "lowest", "agent"}
property LANGUAGE_CHOICES : {"auto", "en", "ko"}
property curDark : false -- appearance resolved once per menu build
property W : 342
property padX : 16 -- both content edges; AppKit starts the main menu's item titles here too (measured on macOS 26)
property CHECK_W : 7 -- a menu with a checked item starts its titles this much further in
property ROW_X : 25 -- content inside an agent panel, whose own edges are at padX
property SECTION_GAP : 10 -- space between agent panels
property SECTION_PAD : 4
property styleOverride : missing value -- preview/tests only: overrides the iconStyle pref
property agentOverride : missing value -- preview/tests only: overrides the top agent
property orderOverride : missing value -- tests only: stands in for the agentOrder pref
property hiddenOverride : missing value -- tests only: stands in for the hiddenAgents pref
property colorOverride : missing value -- preview/tests only: true/false overrides the iconColor pref
property paceDeltaOverride : missing value -- preview/tests only: overrides the paceDelta pref
property languageOverride : missing value -- preview/tests only: overrides the language pref
property costsOverride : missing value -- preview/tests only: overrides the costAnalysis pref
property stepOverride : missing value -- preview/tests only: stands in for the refreshStep pref
property autoStartOverride : missing value -- tests only: overrides the autoStartClaude pref
property AUTOSTART_RETRY : 900
property lastAutoStartFetch : missing value -- monotonic time
property refetchWanted : false -- something was turned on during a fetch that may have skipped it
property forceDark : missing value -- preview only: true/false overrides the system appearance
property cachePathOverride : missing value -- tests only
property nowOverride : missing value -- tests only
property uptimeOverride : missing value -- tests only
property fetchLauncherOverride : missing value -- tests only
property startupStateOverride : missing value -- tests only: {session dictionary, display asleep}

-- Strings in English and Korean, in that order.
property localizedStrings : {¬
	|five_hour|:{"5h", "5시간"}, ¬
	|weekly|:{"Weekly", "주간"}, ¬
	|day_unit|:{"d", "일"}, ¬
	|hour_unit|:{"h", "시간"}, ¬
	|minute_unit|:{"m", "분"}, ¬
	|ago|:{"ago", "전"}, ¬
	|reset_date_format|:{"MMM d, HH:mm", "MM/dd HH:mm"}, ¬
	|reset_year_format|:{"MMM d, yyyy, HH:mm", "yyyy/MM/dd HH:mm"}, ¬
	|update_time_format|:{"HH:mm", "HH:mm"}, ¬
	|reset_unknown|:{"Reset time unknown", "리셋 시간 알 수 없음"}, ¬
	|reset_expired|:{"Reset · awaiting update", "리셋됨 · 갱신 대기"}, ¬
	|age_unknown|:{"Snapshot age unknown", "스냅샷 경과 시간 알 수 없음"}, ¬
	|warn|:{"▲ Running low", "▲ 여유 적음"}, ¬
	|crit|:{"▲ Almost out", "▲ 거의 소진"}, ¬
	|tightest_limit|:{"Tightest limit", "가장 빠듯한 한도"}, ¬
	|selected_agent|:{"Top agent", "대표 에이전트"}, ¬
	|remaining|:{"left", "남음"}, ¬
	|updated|:{"Updated", "업데이트"}, ¬
	|fetching|:{"Fetching…", "조회 중…"}, ¬
	|loading|:{"Loading usage…", "사용량을 불러오는 중…"}, ¬
	|icon|:{"Display", "표시 설정"}, ¬
	|vbars|:{"3 bars · vertical", "막대 3개 · 세로"}, ¬
	|hbars|:{"3 bars · horizontal", "막대 3개 · 가로"}, ¬
	|lowest|:{"Lowest %", "최저 %"}, ¬
	|agent|:{"Top agent %", "대표 에이전트 %"}, ¬
	|color_icon|:{"Color icon", "컬러 아이콘"}, ¬
	|pace_delta|:{"Show vs. pace", "페이스 대비 표시"}, ¬
	|ahead_of_pace|:{"%@ ahead of pace", "페이스보다 %@ 여유"}, ¬
	|behind_pace|:{"%@ behind pace", "페이스보다 %@ 초과 사용"}, ¬
	|on_pace|:{"On pace", "페이스와 동일"}, ¬
	|agent_to_show|:{"Agents to show", "표시할 에이전트"}, ¬
	|cost_analysis|:{"Cost analysis", "사용금액 분석"}, ¬
	|refresh|:{"Refresh", "새로 고침"}, ¬
	|quit|:{"Quit UsageBar", "UsageBar 종료"}, ¬
	|language|:{"Language", "언어"}, ¬
	|language_auto|:{"Automatic (System)", "자동 (시스템)"}, ¬
	|language_en|:{"English", "English"}, ¬
	|language_ko|:{"한국어", "한국어"}, ¬
	|timeout|:{"Timed out", "시간 초과"}, ¬
	|no_snapshot|:{"No snapshot", "스냅샷 없음"}, ¬
	|unreadable_snapshot|:{"Couldn’t read snapshot", "스냅샷을 읽을 수 없음"}, ¬
	|no_data|:{"No data", "데이터 없음"}, ¬
	|not_installed|:{"Not installed", "설치되지 않음"}, ¬
	|cli_error|:{"agy error", "agy 오류"}, ¬
	|unparsed|:{"Couldn’t parse output", "출력을 해석할 수 없음"}, ¬
	|read_failed|:{"Couldn’t read data", "데이터를 읽을 수 없음"}, ¬
	|invalid_usage|:{"Couldn’t read usage", "사용량을 읽을 수 없음"}, ¬
	|invalid_reset|:{"Couldn’t read reset time", "리셋 시간을 읽을 수 없음"}, ¬
	|invalid_window|:{"Couldn’t read usage window", "사용량 기간을 읽을 수 없음"}} & {¬
	|cost_tip|:{"Weekly API price estimate / subscription cost. The cost is one week of the plan times the quota used or the time elapsed, whichever is larger, so running below pace lowers x. x is the API estimate divided by that cost. ≥ marks a lower bound. Without a valid weekly reset, amounts cover the last 7 days.", "주간 API 요금 추정액 / 구독료입니다. 구독료는 1주 요금에 쿼터 사용률과 시간 경과율 중 큰 값을 곱합니다. 페이스보다 덜 쓰면 x가 낮아집니다. x는 API 추정액이 구독료의 몇 배인지 나타냅니다. ≥는 최솟값입니다. 유효한 주간 리셋 시각이 없으면 최근 7일을 계산합니다."}, ¬
	|auto_start|:{"Start Claude 5h window after reset", "Claude 리셋 후 5시간 창 자동 시작"}, ¬
	|calculating|:{"Calculating…", "계산 중…"}, ¬
	|no_supported_cli|:{"No supported CLI or app installed", "설치된 지원 CLI나 앱이 없습니다"}, ¬
	|no_agents_shown|:{"No agents switched on in Settings", "설정에서 표시할 에이전트를 켜세요"}, ¬
	|settings|:{"Settings", "설정"}, ¬
	|refresh_rate|:{"Refresh interval", "재조회 간격"}, ¬
	|rate_values|:{"%1s on open · %2s otherwise", "열 때 %1초 · 평소 %2초"}, ¬
	|rate_tip|:{"Minimum time between automatic refreshes, when you open the menu and in the background.", "자동 재조회 사이의 최소 간격입니다. 메뉴를 열 때와 백그라운드에 각각 적용됩니다."}, ¬
	|signed_out|:{"Sign in to the app first", "앱에 로그인하세요"}, ¬
	|cache_read_failed|:{"Couldn’t read usage cache", "사용량 캐시를 읽을 수 없음"}, ¬
	|cache_stale|:{"Usage cache is stale", "사용량 캐시가 오래됨"}, ¬
	|cache_time_unknown|:{"Cache age unknown", "캐시 경과 시간 알 수 없음"}, ¬
	|fetch_launch_failed|:{"Couldn’t start usage refresh", "사용량 조회를 시작할 수 없음"}, ¬
	|fetch_failed|:{"Usage refresh failed", "사용량 조회 실패"}, ¬
	|fetch_slow|:{"Usage refresh is taking longer than expected", "사용량 조회 지연 중"}}

on run
	my performSelectorOnMainThread:"setupItem:" withObject:(missing value) waitUntilDone:true
	my startMonitoring()
end run

-- The applet never frees a progress object that it makes for each idle call, about 1.3 KB
-- (measured on macOS 26.2), so a timer does the regular work and idle hardly ever runs.
on idle
	return 86400
end idle

on tick:aTimer
	if restarted then
		quit
		return
	end if
	my serviceRefresh()
	if my restartDue(my nowEpoch()) then my restartApp()
end tick:

-- Never while the menu is open or a collection is running.
on restartDue(nowE)
	if launchedEpoch is 0 or menuOpen or fetchTask is not missing value then return false
	return nowE - launchedEpoch ≥ RESTART_AFTER
end restartDue

-- Quit only once the new copy is running. If it cannot start, carry on and try again in an hour.
on restartApp()
	set launchedCopy to missing value
	try
		set appURL to current application's NSBundle's mainBundle()'s bundleURL()
		-- 524288 + 512: NSWorkspaceLaunchNewInstance, NSWorkspaceLaunchWithoutActivation
		set launchedCopy to current application's NSWorkspace's sharedWorkspace()'s launchApplicationAtURL:appURL options:524800 configuration:(current application's NSDictionary's dictionary()) |error|:(missing value)
	end try
	if launchedCopy is missing value then
		set launchedEpoch to (my nowEpoch()) - RESTART_AFTER + 3600
		return
	end if
	set restarted to true
	quit
end restartApp

-- ---------------------------------------------------------------- refresh policy

on nowEpoch()
	if nowOverride is not missing value then return nowOverride
	return (current application's NSDate's |date|()'s timeIntervalSince1970()) as real
end nowEpoch

on monotonicTime()
	if uptimeOverride is not missing value then return uptimeOverride
	return (current application's NSProcessInfo's processInfo()'s systemUptime()) as real
end monotonicTime

on startMonitoring()
	set launchedEpoch to my nowEpoch()
	my registerObservers()
	current application's NSTimer's scheduledTimerWithTimeInterval:tickSeconds target:me selector:"tick:" userInfo:(missing value) repeats:true
	my startScheduledFetch(REFRESH_INTERVAL * (my refreshScale()), my isSuppressed())
end startMonitoring

on serviceRefresh()
	set fetchChanged to my pollFetch()
	set cacheChanged to my reloadIfChanged()
	if my startScheduledFetch(REFRESH_INTERVAL * (my refreshScale()), my isSuppressed()) then set fetchChanged to true
	if my startAutoStartFetch(my nowEpoch(), my monotonicTime()) then set fetchChanged to true
	if menuOpen then
		-- With rows on screen, a fetch starting or ending only changes the footer.
		if cacheChanged or (fetchChanged and usageRows is {}) or (rebuildWanted and not (my menuBusy())) then
			my rebuildMenu()
		else
			my updateMenuTiming()
		end if
	else if cacheChanged and theMenu is not missing value then
		-- Build now, so that the menu opens at once later.
		my performSelectorOnMainThread:"prepareMenu:" withObject:(missing value) waitUntilDone:true
	end if
end serviceRefresh

-- slider notch, from 0
on refreshStep()
	set chosen to stepOverride
	try
		if chosen is missing value then
			set v to current application's NSUserDefaults's standardUserDefaults()'s objectForKey:"refreshStep"
			if v is missing value then return DEFAULT_STEP
			set chosen to v as integer
		end if
		if chosen ≥ 0 and chosen < (count of REFRESH_SCALES) then return chosen
	end try
	return DEFAULT_STEP
end refreshStep

on refreshScale()
	return item ((my refreshStep()) + 1) of REFRESH_SCALES
end refreshScale

on staleLimit()
	set twoRefreshes to 2 * REFRESH_INTERVAL * (my refreshScale())
	if twoRefreshes > STALE_AFTER then return twoRefreshes
	return STALE_AFTER
end staleLimit

-- pure decision, unit-tested: due when not suppressed and the interval has passed
on fetchDue(uptime, lastStart, interval, suppressed)
	if suppressed then return false
	if lastStart is missing value then return true
	return (uptime - lastStart) ≥ interval
end fetchDue

on startScheduledFetch(interval, suppressed)
	if not my fetchDue(my monotonicTime(), lastFetchStart, interval, suppressed) then return false
	return my startFetch()
end startScheduledFetch

-- With auto-start on, the collector has to run once the Claude 5h window ends,
-- also while nobody is looking.
on autoStartFetchDue(rowList, nowE, uptime, lastStart)
	if lastStart is not missing value and uptime - lastStart < AUTOSTART_RETRY then return false
	repeat with r in rowList
		if |agent| of r is "Claude" and |label| of r is "5h" and |error| of r is "" then
			return nowE ≥ (|reset| of r) + 5
		end if
	end repeat
	return false
end autoStartFetchDue

on startAutoStartFetch(nowE, uptime)
	if not my autoStartEnabled() or "Claude" is in my hiddenAgents() then return false
	if not my autoStartFetchDue(allRows, nowE, uptime, lastAutoStartFetch) then return false
	if not (my startFetch()) then return false
	set lastAutoStartFetch to uptime
	return true
end startAutoStartFetch

-- Suppress background refresh while the display, screen or session is inactive.
on isSuppressed()
	return displayAsleep or screensaverOn or screenLocked or sessionInactive
end isSuppressed

on pollFetch()
	if fetchTask is missing value then return false
	-- Only the task we launched can complete this request. Cache writes are independent.
	if not ((fetchTask's isRunning()) as boolean) then
		set exitStatus to (fetchTask's terminationStatus()) as integer
		set fetchTask to missing value
		set fetchInFlight to false
		set fetchIssue to ""
		if exitStatus is not 0 then set fetchIssue to "fetch_failed"
		if refetchWanted then
			set refetchWanted to false
			my startFetch()
		end if
		return true
	end if
	if fetchInFlight and ((my monotonicTime()) - lastFetchStart ≥ FETCH_TIMEOUT) then
		set fetchInFlight to false
		set fetchIssue to "fetch_slow"
		return true
	end if
	return false
end pollFetch

on registerObservers()
	set wsnc to current application's NSWorkspace's sharedWorkspace()'s notificationCenter()
	wsnc's addObserver:me selector:"displaySlept:" |name|:(current application's NSWorkspaceScreensDidSleepNotification) object:(missing value)
	wsnc's addObserver:me selector:"displayWoke:" |name|:(current application's NSWorkspaceScreensDidWakeNotification) object:(missing value)
	wsnc's addObserver:me selector:"sessionResigned:" |name|:(current application's NSWorkspaceSessionDidResignActiveNotification) object:(missing value)
	wsnc's addObserver:me selector:"sessionActivated:" |name|:(current application's NSWorkspaceSessionDidBecomeActiveNotification) object:(missing value)
	set dnc to current application's NSDistributedNotificationCenter's defaultCenter()
	dnc's addObserver:me selector:"saverStarted:" |name|:"com.apple.screensaver.didstart" object:(missing value)
	dnc's addObserver:me selector:"saverStopped:" |name|:"com.apple.screensaver.didstop" object:(missing value)
	dnc's addObserver:me selector:"lockedOn:" |name|:"com.apple.screenIsLocked" object:(missing value)
	dnc's addObserver:me selector:"lockedOff:" |name|:"com.apple.screenIsUnlocked" object:(missing value)
	if startupStateOverride is missing value then
		set sessionDict to my consoleSessionDict()
		set displayAsleep to false
		try
			set displayID to current application's CGMainDisplayID()
			set displayAsleep to displayID is not 0 and ((current application's CGDisplayIsAsleep(displayID)) as integer) > 0
		end try
	else
		set {sessionDict, displayAsleep} to startupStateOverride
	end if
	set {sessionInactive, screenLocked} to my sessionFlags(sessionDict)
end registerObservers

-- Fail open: an unreadable session state must never stop background refresh.
on sessionFlags(sessionDict)
	set inactiveFlag to false
	set lockedState to false
	try
		set onConsole to sessionDict's objectForKey:"kCGSSessionOnConsoleKey"
		if onConsole is not missing value then set inactiveFlag to not ((onConsole's boolValue()) as boolean)
		set lockedFlag to sessionDict's objectForKey:"CGSSessionScreenIsLocked"
		if lockedFlag is not missing value then set lockedState to (lockedFlag's boolValue()) as boolean
	on error
		return {false, false}
	end try
	return {inactiveFlag, lockedState}
end sessionFlags

-- CGSessionCopyCurrentDictionary() returns a CFDictionary that AppleScriptObjC cannot
-- message, so read this user's entry from IOConsoleUsers as a real NSDictionary instead.
on consoleSessionDict()
	try
		set plistText to do shell script "/usr/sbin/ioreg -n Root -d1 -a"
		set plistData to (current application's NSString's stringWithString:plistText)'s dataUsingEncoding:(current application's NSUTF8StringEncoding)
		set rootValue to current application's NSPropertyListSerialization's propertyListWithData:plistData options:0 format:(missing value) |error|:(missing value)
		if rootValue is missing value then return missing value
		set consoleUsers to rootValue's objectForKey:"IOConsoleUsers"
		if consoleUsers is missing value then return missing value
		set userName to current application's NSUserName()
		repeat with i from 0 to ((consoleUsers's |count|()) as integer) - 1
			set entry to (consoleUsers's objectAtIndex:i)
			if ((entry's objectForKey:"kCGSSessionUserNameKey")'s isEqualToString:userName) as boolean then return entry
		end repeat
	end try
	return missing value
end consoleSessionDict

on displaySlept:aNote
	set displayAsleep to true
end displaySlept:

on displayWoke:aNote
	set displayAsleep to false
end displayWoke:

on saverStarted:aNote
	set screensaverOn to true
end saverStarted:

on saverStopped:aNote
	set screensaverOn to false
end saverStopped:

on lockedOn:aNote
	set screenLocked to true
end lockedOn:

on lockedOff:aNote
	set screenLocked to false
end lockedOff:

on sessionResigned:aNote
	set sessionInactive to true
end sessionResigned:

on sessionActivated:aNote
	set sessionInactive to false
end sessionActivated:

on quit
	if statusItem is not missing value then current application's NSStatusBar's systemStatusBar()'s removeStatusItem:statusItem
	continue quit
end quit

-- ---------------------------------------------------------------- data

on cachePath()
	if cachePathOverride is not missing value then return cachePathOverride
	-- "path to home folder" leaks about 350 bytes a call, and this runs on every tick.
	return (current application's NSHomeDirectory() as text) & "/Library/Caches/UsageBar/usage.json"
end cachePath

on startFetch()
	if fetchTask is not missing value then return false
	set lastFetchStart to my monotonicTime()
	set fetchIssue to ""
	try
		if fetchLauncherOverride is missing value then
			set fetcher to current application's NSBundle's mainBundle()'s pathForResource:"fetch" ofType:"scpt"
			if fetcher is missing value then error "Collector is missing"
			set fm to current application's NSFileManager's defaultManager()
			if not ((fm's isReadableFileAtPath:fetcher) as boolean) then error "Collector is missing or unreadable"
			set fetchTask to my launchFetchTask("/usr/bin/osascript", {fetcher})
		else
			set fetchTask to fetchLauncherOverride's launchFetch()
		end if
		if fetchTask is missing value then error "Collector launch failed"
		set fetchInFlight to true
	on error
		set fetchIssue to "fetch_launch_failed"
	end try
	return true
end startFetch

on launchFetchTask(executablePath, taskArguments)
	set workerTask to current application's NSTask's alloc()'s init()
	workerTask's setExecutableURL:(current application's NSURL's fileURLWithPath:executablePath)
	workerTask's setArguments:taskArguments
	set nullHandle to current application's NSFileHandle's fileHandleWithNullDevice()
	workerTask's setStandardInput:nullHandle
	workerTask's setStandardOutput:nullHandle
	workerTask's setStandardError:nullHandle
	if not ((workerTask's launchAndReturnError:(missing value)) as boolean) then error "Could not launch collector"
	return workerTask
end launchFetchTask

on reloadIfChanged()
	set p to my cachePath()
	set fm to current application's NSFileManager's defaultManager()
	try
		set attrs to fm's attributesOfItemAtPath:p |error|:(missing value)
		if attrs is missing value then error "Missing cache file"
		if (attrs's fileType() as text) is not (current application's NSFileTypeRegular as text) then error "Invalid cache file"
		if (attrs's fileSize() as real) > CACHE_BYTE_LIMIT then error "Usage cache is too large"
		set cacheHandle to current application's NSFileHandle's fileHandleForReadingAtPath:p
		if cacheHandle is missing value then error "Unreadable cache file"
		try
			set rawJSON to cacheHandle's readDataOfLength:(CACHE_BYTE_LIMIT + 1)
		on error readMessage number readNumber
			cacheHandle's closeFile()
			error readMessage number readNumber
		end try
		cacheHandle's closeFile()
		if (rawJSON's |length|() as integer) > CACHE_BYTE_LIMIT then error "Usage cache is too large"
		-- Compare bounded bytes so even same-size, same-mtime rewrites are observed.
		if lastCacheData is not missing value and ((rawJSON's isEqualToData:lastCacheData) as boolean) then
			set changed to cacheReadFailed
			set cacheReadFailed to false
			return changed
		end if
		set parsed to current application's NSJSONSerialization's JSONObjectWithData:rawJSON options:0 |error|:(missing value)
		set {nextRows, nextAbsent, nextUpdated} to my validatedCache(parsed)
	on error
		set changed to not cacheReadFailed
		set cacheReadFailed to true
		return changed
	end try
	set allRows to nextRows
	set usageRows to my arrangedRows(nextRows)
	set builtState to missing value
	set absentAgents to nextAbsent
	set updatedEpoch to nextUpdated
	set lastCacheData to rawJSON
	set cacheReadFailed to false
	if statusItem is not missing value then my performSelectorOnMainThread:"refreshTitle:" withObject:(missing value) waitUntilDone:true
	return true
end reloadIfChanged

on validatedCache(parsed)
	if parsed is missing value then error "Unreadable cache JSON"
	if not ((parsed's isKindOfClass:(current application's NSDictionary)) as boolean) then error "Invalid cache root"
	set rowArray to parsed's objectForKey:"rows"
	if rowArray is missing value then error "Missing cache rows"
	if not ((rowArray's isKindOfClass:(current application's NSArray)) as boolean) then error "Invalid cache rows"
	-- The array bridge preserves the distinction between JSON booleans and numbers.
	set decoded to item 1 of ((current application's NSArray's arrayWithObject:parsed) as list)
	set cacheEpoch to |updated| of decoded
	-- Keep timestamps within the four-digit-year range of the date formatter.
	my validateNumber(cacheEpoch, 0, MAX_EPOCH)
	if cacheEpoch is 0 then error "Invalid cache update time"
	set normalized to {}
	set planShape to current application's NSPredicate's predicateWithFormat:"SELF MATCHES %@" argumentArray:{"[A-Za-z0-9][A-Za-z0-9 ._()+-]{0,99}"}
	repeat with entry in (|rows| of decoded)
		if class of (contents of entry) is not record then error "Invalid cache row"
		set r to (contents of entry) & {|pace|:-1, |reset|:0, |reset_expired|:false, |age|:-1, |error|:"", |error_detail|:"", |absent|:false}
		set tier to |plan| of (r & {|plan|:""})
		if class of tier is not text or not ((planShape's evaluateWithObject:tier) as boolean) then set r to {|plan|:""} & r
		repeat with fieldValue in {|group| of r, |agent| of r, |key| of r, |sub| of r, |label| of r, |state| of r, |error| of r, |error_detail| of r}
			if class of (contents of fieldValue) is not text then error "Invalid cache row text"
		end repeat
		if class of (|absent| of r) is not boolean or class of (|reset_expired| of r) is not boolean then error "Invalid cache row flag"
		repeat with pct in {|used| of r, |remaining| of r, |pace| of r}
			my validateNumber(contents of pct, -1, 100)
		end repeat
		if not my numberInRange(|age| of r, 0, cacheEpoch) then set r to {|age|:-1} & r
		if not my numberInRange(|reset| of r, 0, MAX_EPOCH) or |reset| of r is 0 then set r to {|reset|:0, |reset_expired|:false, |pace|:-1} & r
		set end of normalized to r
	end repeat
	set {nextRows, nextAbsent} to my splitRows(normalized)
	return {nextRows, nextAbsent, cacheEpoch}
end validatedCache

on validateNumber(numberValue, minValue, maxValue)
	if not my numberInRange(numberValue, minValue, maxValue) then error "Invalid cache number"
end validateNumber

on numberInRange(numberValue, minValue, maxValue)
	set valueClass to class of numberValue
	if valueClass is not integer and valueClass is not real then return false
	return numberValue ≥ minValue and numberValue ≤ maxValue
end numberInRange

-- {rows of installed agents, names of agents that are not installed}
on splitRows(allRows)
	set kept to {}
	set gone to {}
	repeat with r in allRows
		set isAbsent to false
		try
			set isAbsent to (|absent| of r) as boolean
		end try
		if isAbsent then
			if (|agent| of r) is not in gone then set end of gone to (|agent| of r) as text
		else
			set end of kept to contents of r
		end if
	end repeat
	return {kept, gone}
end splitRows

on presentAgents()
	set out to {}
	repeat with nm in my shownAgents()
		if (contents of nm) is not in absentAgents then set end of out to contents of nm
	end repeat
	return out
end presentAgents

-- Known names from a saved list, in its order and in their canonical spelling.
on knownAgents(k)
	set out to {}
	try
		set saved to current application's NSUserDefaults's standardUserDefaults()'s stringArrayForKey:k
		if saved is missing value then return out
		repeat with savedName in (saved as list)
			repeat with nm in AGENTS
				if (savedName as text) is (contents of nm) and (contents of nm) is not in out then set end of out to contents of nm
			end repeat
		end repeat
	end try
	return out
end knownAgents

-- Every agent, top to bottom. Before the first drag, the agent once chosen for the icon leads.
on agentOrder()
	if orderOverride is not missing value then
		set out to orderOverride
	else
		set out to my knownAgents("agentOrder")
		if out is {} then set out to {my prefChoice("iconAgent", AGENTS, "Claude")}
	end if
	repeat with nm in AGENTS
		if (contents of nm) is not in out then set out to out & {contents of nm}
	end repeat
	return out
end agentOrder

on hiddenAgents()
	if hiddenOverride is not missing value then return hiddenOverride
	return my knownAgents("hiddenAgents")
end hiddenAgents

on shownAgents()
	set hiddenNames to my hiddenAgents()
	set out to {}
	repeat with nm in my agentOrder()
		if (contents of nm) is not in hiddenNames then set end of out to contents of nm
	end repeat
	return out
end shownAgents

on arrangedRows(rowList)
	set out to {}
	repeat with nm in my shownAgents()
		repeat with r in rowList
			if |agent| of r is (contents of nm) then set end of out to contents of r
		end repeat
	end repeat
	return out
end arrangedRows

on rearrange()
	set usageRows to my arrangedRows(allRows)
	my refreshTitle:(missing value)
end rearrange

-- ---------------------------------------------------------------- localization

on languageChoice()
	if languageOverride is not missing value then return languageOverride
	return my prefChoice("language", LANGUAGE_CHOICES, "auto")
end languageChoice

on languageFor(choiceName, preferred)
	if choiceName is "ko" or choiceName is "en" then return choiceName
	if preferred is not {} then
		set firstLang to item 1 of preferred as text
		if firstLang is "ko" or firstLang starts with "ko-" or firstLang starts with "ko_" then return "ko"
	end if
	return "en"
end languageFor

on uiLanguage()
	return my languageFor(my languageChoice(), (current application's NSLocale's preferredLanguages()) as list)
end uiLanguage

property stringsDict : missing value -- localizedStrings, bridged once

on tr(stringKey)
	set entryIndex to 0
	if my uiLanguage() is "ko" then set entryIndex to 1
	if stringsDict is missing value then set stringsDict to current application's NSDictionary's dictionaryWithDictionary:localizedStrings
	set pair to stringsDict's objectForKey:stringKey
	return (pair's objectAtIndex:entryIndex) as text
end tr

on fmtDate(epoch, formatKey)
	set f to current application's NSDateFormatter's alloc()'s init()
	set localeID to "en_US_POSIX" -- fixed 24h HH:mm regardless of the user's 12h setting
	if my uiLanguage() is "ko" then set localeID to "ko_KR"
	f's setLocale:(current application's NSLocale's localeWithLocaleIdentifier:localeID)
	f's setDateFormat:(my tr(formatKey))
	return (f's stringFromDate:(current application's NSDate's dateWithTimeIntervalSince1970:epoch)) as text
end fmtDate

on durationText(secs)
	if secs < 0 then set secs to 0
	if secs ≥ 86400 then return ((secs div 86400) as text) & my tr("day_unit") & " " & (((secs mod 86400) div 3600) as text) & my tr("hour_unit")
	set totalMin to (secs div 60) as integer
	set hh to totalMin div 60
	set mm to (totalMin mod 60) as text
	if hh > 0 then
		if (count of mm) < 2 then set mm to "0" & mm
		return (hh as text) & my tr("hour_unit") & " " & mm & my tr("minute_unit")
	end if
	return mm & my tr("minute_unit")
end durationText

on windowText(lbl)
	if lbl is "5h" then return my tr("five_hour")
	if lbl is "7d" then return my tr("weekly")
	return lbl
end windowText

on resetText(rowRec)
	set resetE to 0
	try
		set resetE to |reset| of rowRec
	end try
	if not my numberInRange(resetE, 0, MAX_EPOCH) or resetE is 0 then return my tr("reset_unknown")
	set wallNow to my nowEpoch()
	if not my numberInRange(wallNow, 0, MAX_EPOCH) then return my tr("reset_unknown")
	set secsLeft to resetE - wallNow
	set resetExpired to false
	try
		set resetExpired to |reset_expired| of rowRec
	end try
	if resetExpired or secsLeft ≤ 0 then return my tr("reset_expired")
	if secsLeft < 86400 then return "↻ " & my durationText(secsLeft)
	set formatKey to "reset_date_format"
	if secsLeft ≥ 31536000 then set formatKey to "reset_year_format"
	set dateLabel to my fmtDate(resetE, formatKey)
	if dateLabel is "" then return my tr("reset_unknown")
	return "↻ " & dateLabel
end resetText

on cacheAge()
	set wallNow to my nowEpoch()
	if not my numberInRange(wallNow, updatedEpoch, MAX_EPOCH) then return missing value
	if updatedEpoch is 0 then return 0
	return wallNow - updatedEpoch
end cacheAge

on ageText(rowRec)
	set snapshotAge to -1
	try
		if |state| of rowRec is "error" then return ""
	end try
	try
		set snapshotAge to |age| of rowRec
	end try
	if not my numberInRange(snapshotAge, 0, MAX_EPOCH) then return my tr("age_unknown")
	set cacheElapsed to my cacheAge()
	if cacheElapsed is missing value then return my tr("age_unknown")
	set snapshotAge to snapshotAge + cacheElapsed
	if snapshotAge ≤ my staleLimit() then return ""
	return my durationText(snapshotAge) & " " & my tr("ago")
end ageText

on errorText(rowRec)
	try
		set code to |error| of rowRec
		set detail to |error_detail| of rowRec
		if code is "cli_error" and detail is not "" then return my tr(code) & " (" & detail & ")"
		if detail is "quota_disabled" then return my tr("invalid_usage")
		if code is "read_failed" and detail is in {"invalid_usage", "invalid_reset", "invalid_window"} then return my tr(detail)
		return my tr(code)
	on error
		-- Older caches have no language-neutral error code.
		return my tr("read_failed")
	end try
end errorText

-- ---------------------------------------------------------------- colours

on isDark()
	if forceDark is not missing value then return forceDark
	set ap to current application's NSApplication's sharedApplication()'s effectiveAppearance()
	set nm to (ap's bestMatchFromAppearancesWithNames:{current application's NSAppearanceNameAqua, current application's NSAppearanceNameDarkAqua}) as text
	return nm contains "Dark"
end isDark

on rgb(c, a)
	return current application's NSColor's colorWithSRGBRed:((item 1 of c) / 255) green:((item 2 of c) / 255) blue:((item 3 of c) / 255) alpha:a
end rgb

-- menu colours use the appearance resolved at the start of buildMenu
on tone(nm)
	return my toneFor(nm, curDark)
end tone

-- Agent names work as keys too, since text comparison ignores case.
on toneFor(nm, dk)
	if nm is "claude" then
		if dk then return my rgb({230, 128, 92}, 1)
		return my rgb({196, 85, 47}, 1)
	else if nm is "codex" then
		if dk then return my rgb({77, 182, 194}, 1)
		return my rgb({31, 127, 140}, 1)
	else if nm is "agy" then
		if dk then return my rgb({110, 155, 255}, 1)
		return my rgb({53, 99, 216}, 1)
	else if nm is "agy2" then
		if dk then return my rgb({143, 162, 214}, 1)
		return my rgb({111, 134, 191}, 1)
	else if nm is "warn" then
		if dk then return my rgb({255, 159, 10}, 1)
		return my rgb({255, 149, 0}, 1)
	else if nm is "warnT" then
		if dk then return my rgb({255, 179, 64}, 1)
		return my rgb({154, 83, 0}, 1)
	else if nm is "crit" then
		if dk then return my rgb({255, 69, 58}, 1)
		return my rgb({255, 59, 48}, 1)
	else if nm is "critT" then
		if dk then return my rgb({255, 105, 97}, 1)
		return my rgb({196, 40, 28}, 1)
	else if nm is "multipleGreen" then
		if dk then return my rgb({82, 232, 134}, 1)
		return my rgb({0, 123, 53}, 1)
	else if nm is "secondary" then
		return current application's NSColor's secondaryLabelColor()
	else if nm is "track" then
		if dk then return my rgb({255, 255, 255}, 0.17)
		return my rgb({0, 0, 0}, 0.11)
	else if nm is "panel" then
		if dk then return my rgb({255, 255, 255}, 0.07)
		return my rgb({0, 0, 0}, 0.05)
	else if nm is "tick" then
		if dk then return my rgb({255, 255, 255}, 0.9)
		return my rgb({0, 0, 0}, 0.86)
	end if
	return current application's NSColor's labelColor()
end toneFor

on stateText(stv)
	if stv is "warn" then return my tone("warnT")
	if stv is "crit" then return my tone("critT")
	return current application's NSColor's labelColor()
end stateText

-- ---------------------------------------------------------------- view helpers

on pctText(v)
	return ((round v rounding as taught in school) as integer as text) & "%"
end pctText

-- Every menu label stays on one line and ends in "…" when it cannot fit.
on newLabel(txt)
	set rawText to current application's NSString's stringWithString:txt
	set textLines to rawText's componentsSeparatedByCharactersInSet:(current application's NSCharacterSet's newlineCharacterSet())
	set f to current application's NSTextField's labelWithString:(textLines's componentsJoinedByString:" ")
	f's setLineBreakMode:(current application's NSLineBreakByTruncatingTail)
	f's setMaximumNumberOfLines:1
	return f
end newLabel

-- mkLabel's parameter w hides the property W, since names ignore case.
on contentRight()
	return W - padX
end contentRight

-- A field insets its text by 2 pt. Widen the ones at the menu's content edges so the text meets the bars and panels.
on mkLabel(parent, txt, sz, wt, col, x, y, w, h, align, tabular)
	if align is (current application's NSTextAlignmentLeft) and (x = padX or x = padX + CHECK_W) then
		set x to x - 2
		set w to w + 2
	else if align is (current application's NSTextAlignmentRight) and x + w > (my contentRight()) - 0.5 then
		set w to w + 2
	end if
	set f to my newLabel(txt)
	if tabular then
		f's setFont:(current application's NSFont's monospacedDigitSystemFontOfSize:sz weight:wt)
	else
		f's setFont:(current application's NSFont's systemFontOfSize:sz weight:wt)
	end if
	f's setTextColor:col
	f's setAlignment:align
	f's setFrame:{{x, y}, {w, h}}
	if ((f's intrinsicContentSize())'s width as real) > w then f's setToolTip:(f's stringValue())
	parent's addSubview:f
	return f
end mkLabel

-- Fields of different font sizes share a line only if their baselines match.
on alignBaseline(fieldView, x, baselineY)
	set newY to baselineY - (my rectH(fieldView's frame())) + ((fieldView's firstBaselineOffsetFromTop()) as real)
	fieldView's setFrameOrigin:{x, newY}
	return newY
end alignBaseline

on mkRect(parent, col, x, y, w, h, radius)
	set b to current application's NSBox's alloc()'s initWithFrame:{{x, y}, {w, h}}
	b's setBoxType:(current application's NSBoxCustom)
	b's setTitlePosition:(current application's NSNoTitle)
	b's setBorderWidth:0
	b's setContentViewMargins:{0, 0}
	b's setCornerRadius:radius
	b's setFillColor:col
	parent's addSubview:b
	return b
end mkRect

-- track + fill (remaining) + pace tick (pace < 0: none)
on mkBar(parent, x, y, w, h, remaining, pace, hueName, stv)
	my mkRect(parent, my tone("track"), x, y, w, h, h / 2)
	if remaining > 0 then
		set fw to w * remaining / 100
		if fw < h then set fw to h
		my mkRect(parent, my tone(hueName), x, y, fw, h, h / 2)
	end if
	if pace ≥ 0 then
		set tx to x + w * pace / 100 - 1
		if tx > x + w - 2 then set tx to x + w - 2
		if tx < x then set tx to x
		if stv is "warn" or stv is "crit" then
			set tc to my tone("warn")
		else
			set tc to my tone("tick")
		end if
		my mkRect(parent, tc, tx, y - 2, 2, h + 4, 1)
	end if
end mkBar

on rectH(fr)
	try
		return (height of |size| of fr) as real
	on error
		return (item 2 of item 2 of fr) as real
	end try
end rectH

on rectW(fr)
	try
		return (width of |size| of fr) as real
	on error
		return (item 1 of item 2 of fr) as real
	end try
end rectW

on mkView(h)
	return current application's NSView's alloc()'s initWithFrame:{{0, 0}, {W, h}}
end mkView

on addViewItem(m, v)
	set mi to current application's NSMenuItem's alloc()'s initWithTitle:"" action:(missing value) keyEquivalent:""
	mi's setView:v
	m's addItem:mi
	return mi
end addViewItem

-- Stack one agent's rows on a faint rounded panel, as a single menu item.
on addSection(rowViews, agentName)
	if rowViews is {} then return
	set stackH to 0
	repeat with rowView in rowViews
		set stackH to stackH + (my rectH(rowView's frame()))
	end repeat
	set v to my mkView(stackH + 2 * SECTION_PAD + SECTION_GAP)
	my mkRect(v, my tone("panel"), padX, SECTION_GAP / 2, W - 2 * padX, stackH + 2 * SECTION_PAD, 8)
	set y to SECTION_GAP / 2 + SECTION_PAD + stackH
	repeat with rowView in rowViews
		set y to y - (my rectH(rowView's frame()))
		rowView's setFrameOrigin:{0, y}
		v's addSubview:rowView
	end repeat
	set end of agentSections to {agentName, my addViewItem(theMenu, v)}
end addSection

-- ---------------------------------------------------------------- dragging agents

-- Menus deliver no gesture events to a script, so watch the pointer while the menu is open.
on trackPointer:aTimer
	if not menuOpen then return
	set isDown to ((current application's NSEvent's pressedMouseButtons()) as integer) mod 2 is 1
	-- Nothing to do while the button is up, or held down elsewhere. Keep the timer cheap.
	if isDown is pointerDown and pressedAgent is "" and draggedAgent is "" then return
	my pointerStep(isDown, my pointParts(current application's NSEvent's mouseLocation()), my monotonicTime())
end trackPointer:

on pointParts(pt)
	try
		return {(x of pt) as real, (y of pt) as real}
	on error
		return {(item 1 of pt) as real, (item 2 of pt) as real}
	end try
end pointParts

-- {left, bottom, width, height} on screen, or missing value while the panel has no window
on sectionFrame(i)
	set {agentName, mi} to item i of agentSections
	set v to mi's view()
	if v is missing value or v's |window|() is missing value then return missing value
	set fr to v's |window|()'s convertRectToScreen:(v's convertRect:(v's |bounds|()) toView:(missing value))
	try
		set corner to my pointParts(origin of fr)
	on error
		set corner to my pointParts(item 1 of fr)
	end try
	return corner & {my rectW(fr), my rectH(fr)}
end sectionFrame

on agentAt(pt)
	repeat with i from 1 to count of agentSections
		set fr to my sectionFrame(i)
		if fr is not missing value then
			set {l, b, frameW, frameH} to fr
			if item 1 of pt ≥ l and item 1 of pt < l + frameW and item 2 of pt ≥ b and item 2 of pt < b + frameH then return item 1 of item i of agentSections
		end if
	end repeat
	return ""
end agentAt

on pointerStep(isDown, pt, uptime)
	if not isDown then
		set pointerDown to false
		set pressedAgent to ""
		if draggedAgent is not "" then my endDrag()
		return
	end if
	if not pointerDown then
		set pointerDown to true
		set pressedAgent to ""
		if not settingsOpen then set pressedAgent to my agentAt(pt)
		set pressStart to uptime
		return
	end if
	if draggedAgent is not "" then
		my followPointer(pt)
		my moveDrag(item 2 of pt)
		return
	end if
	if pressedAgent is "" then return
	if my agentAt(pt) is not pressedAgent then
		set pressedAgent to "" -- left the panel before the hold was over
	else if uptime - pressStart ≥ DRAG_HOLD then
		my beginDrag(pt)
	end if
end pointerStep

on sectionIndex(agentName)
	repeat with i from 1 to count of agentSections
		if item 1 of item i of agentSections is agentName then return i
	end repeat
	return 0
end sectionIndex

on beginDrag(pt)
	set i to my sectionIndex(pressedAgent)
	if i is 0 then return
	set draggedAgent to pressedAgent
	set {agentName, sectionItem} to item i of agentSections
	set fr to my sectionFrame(i)
	if fr is not missing value and sectionItem's view()'s |window|() is not missing value then
		set {l, b, frameW, frameH} to fr
		set dragWindow to my floatingCopy(sectionItem's view())
		set dragGrab to {(item 1 of pt) - l - padX, (item 2 of pt) - b - SECTION_GAP / 2}
		my followPointer(pt)
		dragWindow's orderFrontRegardless()
		my startDragTimer(1 / 60)
	end if
	-- What stays in the menu marks the place where the panel will land.
	sectionItem's view()'s setAlphaValue:0.25
	-- Releasing the button over an action must not run it. The rebuild after the drag restores them.
	repeat with mi in (theMenu's itemArray()) as list
		if mi's view() is missing value then mi's setEnabled:false
	end repeat
end beginDrag

-- A borderless window above the menu with a picture of the panel. It never takes the mouse.
on floatingCopy(v)
	set panelW to W - 2 * padX
	set panelH to (my rectH(v's |bounds|())) - SECTION_GAP
	set panelRect to {{padX, SECTION_GAP / 2}, {panelW, panelH}}
	set rep to v's bitmapImageRepForCachingDisplayInRect:panelRect
	v's cacheDisplayInRect:panelRect toBitmapImageRep:rep
	set img to current application's NSImage's alloc()'s initWithSize:{panelW, panelH}
	img's addRepresentation:rep
	set win to current application's NSPanel's alloc()'s initWithContentRect:{{0, 0}, {panelW, panelH}} styleMask:(current application's NSWindowStyleMaskNonactivatingPanel) backing:(current application's NSBackingStoreBuffered) defer:false
	win's setReleasedWhenClosed:false
	win's setAppearance:(v's effectiveAppearance())
	win's setOpaque:false
	win's setBackgroundColor:(current application's NSColor's clearColor())
	win's setAlphaValue:0.8
	win's setHasShadow:true
	win's setIgnoresMouseEvents:true
	win's setLevel:((current application's NSPopUpMenuWindowLevel) + 1)
	set backdrop to my mkRect(win's contentView(), current application's NSColor's windowBackgroundColor(), 0, 0, panelW, panelH, 8)
	backdrop's setBorderColor:(current application's NSColor's separatorColor())
	backdrop's setBorderWidth:1
	set imgView to current application's NSImageView's alloc()'s initWithFrame:{{0, 0}, {panelW, panelH}}
	imgView's setImage:img
	win's contentView()'s addSubview:imgView
	return win
end floatingCopy

on followPointer(pt)
	if dragWindow is missing value then return
	dragWindow's setFrameOrigin:{(item 1 of pt) - (item 1 of dragGrab), (item 2 of pt) - (item 2 of dragGrab)}
end followPointer

-- Past the middle of a neighbour, that neighbour moves to the other side of the dragged panel.
on moveDrag(pointerY)
	set i to my sectionIndex(draggedAgent)
	repeat with stepRef in {-1, 1}
		set d to contents of stepRef -- a loop variable is a reference and never equals a number
		set j to i + d
		if j ≥ 1 and j ≤ (count of agentSections) then
			set fr to my sectionFrame(j)
			if fr is not missing value then
				set middleY to (item 2 of fr) + (item 4 of fr) / 2
				if (d is -1 and pointerY > middleY) or (d is 1 and pointerY < middleY) then
					set movedSection to item j of agentSections
					set {movedName, movedItem} to movedSection
					set {draggedName, draggedItem} to item i of agentSections
					set menuIndex to (theMenu's indexOfItem:draggedItem) as integer
					theMenu's removeItem:movedItem
					theMenu's insertItem:movedItem atIndex:menuIndex
					set item j of agentSections to item i of agentSections
					set item i of agentSections to movedSection
					return
				end if
			end if
		end if
	end repeat
end moveDrag

-- Hidden and absent agents keep their places. The visible ones fill the rest in their new order.
on endDrag()
	set draggedAgent to ""
	if dragWindow is not missing value then
		dragWindow's orderOut:(missing value)
		set dragWindow to missing value
		if menuOpen then my startDragTimer(0.05)
	end if
	set newNames to {}
	repeat with pair in agentSections
		set end of newNames to item 1 of pair
	end repeat
	set oldOrder to my agentOrder()
	set newOrder to {}
	set n to 0
	repeat with nm in oldOrder
		if (contents of nm) is in newNames then
			set n to n + 1
			set end of newOrder to item n of newNames
		else
			set end of newOrder to contents of nm
		end if
	end repeat
	if newOrder is not oldOrder then
		if orderOverride is not missing value then
			set orderOverride to newOrder
		else
			my setPref("agentOrder", newOrder)
		end if
		my rearrange()
	end if
	if menuOpen then my rebuildMenu()
end endDrag

-- 20 Hz to notice a press, 60 Hz to follow a drag
on startDragTimer(secs)
	my stopDragTimer()
	set dragTimer to current application's NSTimer's timerWithTimeInterval:secs target:me selector:"trackPointer:" userInfo:(missing value) repeats:true
	current application's NSRunLoop's mainRunLoop()'s addTimer:dragTimer forMode:(current application's NSRunLoopCommonModes)
end startDragTimer

on stopDragTimer()
	if dragTimer is missing value then return
	dragTimer's invalidate()
	set dragTimer to missing value
end stopDragTimer

-- ---------------------------------------------------------------- status title

-- icon style: "vbars" | "hbars" | "lowest" | "agent"  (NSUserDefaults iconStyle)
-- a saved string pref, returned in its canonical spelling from allowed, else fallback
-- (comparison ignores case, so a value saved as "agy" before the rename reads as "Agy")
on prefChoice(k, allowed, fallback)
	set v to current application's NSUserDefaults's standardUserDefaults()'s stringForKey:k
	if v is missing value then return fallback
	set v to v as text
	repeat with a in allowed
		if v = (contents of a) then return contents of a
	end repeat
	return fallback
end prefChoice

on iconStyle()
	if styleOverride is not missing value then return styleOverride
	return my prefChoice("iconStyle", ICON_STYLES, "lowest")
end iconStyle

-- the top agent in the menu ("" if none)
on iconAgent()
	if agentOverride is not missing value then return agentOverride
	set names to my presentAgents()
	if names is {} then return ""
	return item 1 of names
end iconAgent

-- colour icon (agent hues) or monochrome (template image / label colour); default colour
on iconColored()
	if colorOverride is not missing value then return colorOverride
	return my prefOnByDefault("iconColor")
end iconColored

on costsEnabled()
	if costsOverride is not missing value then return costsOverride
	return my prefOnByDefault("costAnalysis")
end costsEnabled

on autoStartEnabled()
	if autoStartOverride is not missing value then return autoStartOverride
	return (current application's NSUserDefaults's standardUserDefaults()'s boolForKey:"autoStartClaude") as boolean
end autoStartEnabled

on prefOnByDefault(k)
	set v to current application's NSUserDefaults's standardUserDefaults()'s objectForKey:k
	if v is missing value then return true
	try
		return v as boolean
	on error
		return true
	end try
end prefOnByDefault

on setPref(k, v)
	current application's NSUserDefaults's standardUserDefaults()'s setObject:v forKey:k
end setPref

on paceDeltaEnabled()
	if paceDeltaOverride is not missing value then return paceDeltaOverride
	return (current application's NSUserDefaults's standardUserDefaults()'s boolForKey:"paceDelta") as boolean
end paceDeltaEnabled

on supportsPaceDelta(styleName)
	return styleName is "lowest" or styleName is "agent"
end supportsPaceDelta

-- Lowest remaining among each agent's widest windows ("" = any present agent).
on lowestIndex(agentName)
	if agentName is not "" then return my widestIndex(agentName)
	set best to 0
	set bestVal to 1000
	repeat with nm in my presentAgents()
		set idx to my widestIndex(contents of nm)
		if idx > 0 then
			set v to |remaining| of item idx of usageRows
			if v < bestVal then
				set bestVal to v
				set best to idx
			end if
		end if
	end repeat
	return best
end lowestIndex

-- window length in minutes from a label like "5h", "7d", "90m" (unknown: 0)
on windowMinutes(lbl)
	try
		set lbl to lbl as text
		set n to (text 1 thru -2 of lbl) as integer
		set u to last character of lbl
		if u is "d" then return n * 1440
		if u is "h" then return n * 60
		if u is "m" then return n
	end try
	return 0
end windowMinutes

-- The summary and icons follow Agy's Gemini quota. Its Claude / GPT quota has rows only.
on countsInSummary(r)
	return |remaining| of r ≥ 0 and |key| of r is not "agy2"
end countsInSummary

-- the agent's widest window (e.g. weekly); ties go to the lowest remaining; 0 if none
on widestIndex(agentName)
	set best to 0
	set bestLen to -1
	set bestVal to 1000
	repeat with i from 1 to count of usageRows
		set r to item i of usageRows
		if (|agent| of r) is agentName and my countsInSummary(r) then
			set ln to my windowMinutes(|label| of r)
			set v to |remaining| of r
			if ln > bestLen or (ln = bestLen and v < bestVal) then
				set best to i
				set bestLen to ln
				set bestVal to v
			end if
		end if
	end repeat
	return best
end widestIndex

-- Keep all rows tied for widest.
on lowestDelta(agentName)
	set candidateAgents to my presentAgents()
	if agentName is not "" then set candidateAgents to {agentName}
	set best to 0
	set bestDelta to missing value
	repeat with nm in candidateAgents
		set idx to my widestIndex(contents of nm)
		if idx > 0 then
			set widestLen to my windowMinutes(|label| of item idx of usageRows)
			repeat with i from 1 to count of usageRows
				set r to item i of usageRows
				if (|agent| of r) is (contents of nm) and my countsInSummary(r) and (my windowMinutes(|label| of r)) = widestLen then
					set rowPace to |pace| of r
					if rowPace ≥ 0 then
						set deltaValue to (|remaining| of r) - rowPace
						-- tie: prefer the row with less left
						if best is 0 or deltaValue < bestDelta or (deltaValue = bestDelta and (|remaining| of r) < (|remaining| of item best of usageRows)) then
							set best to i
							set bestDelta to deltaValue
						end if
					end if
				end if
			end repeat
		end if
	end repeat
	return {best, bestDelta}
end lowestDelta

on percentSelection(styleName, showDelta)
	set agentName to ""
	if styleName is "agent" and (my iconAgent()) is not in absentAgents then set agentName to my iconAgent()
	if showDelta then
		set deltaChoice to my lowestDelta(agentName)
		if item 1 of deltaChoice > 0 then return deltaChoice
	end if
	return {my lowestIndex(agentName), missing value}
end percentSelection

on deltaText(deltaValue)
	set roundedDelta to round deltaValue rounding as taught in school
	if roundedDelta > 0 then return "+" & my pctText(roundedDelta) & "p"
	if roundedDelta < 0 then return "−" & my pctText(-roundedDelta) & "p"
	return "0%p"
end deltaText

on deltaDescription(deltaValue)
	set roundedDelta to round deltaValue rounding as taught in school
	if roundedDelta = 0 then return my tr("on_pace")
	set phraseKey to "ahead_of_pace"
	if roundedDelta < 0 then
		set phraseKey to "behind_pace"
		set roundedDelta to -roundedDelta
	end if
	set phrase to current application's NSString's stringWithString:(my tr(phraseKey))
	return (phrase's stringByReplacingOccurrencesOfString:"%@" withString:(my pctText(roundedDelta) & "p")) as text
end deltaDescription

-- hero row: the chosen agent's widest window in agent mode, otherwise the lowest overall
on heroIndex()
	-- The same row the icon shows, so the two always name the same agent.
	set styleName to my iconStyle()
	set {idx, deltaValue} to my percentSelection(styleName, (my supportsPaceDelta(styleName)) and (my paceDeltaEnabled()))
	if styleName is "agent" and idx > 0 then return {idx, my tr("selected_agent")}
	if idx is 0 then set idx to my lowestIndex("")
	return {idx, my tr("tightest_limit")}
end heroIndex

on menuBarIsDark()
	try
		set ap to statusItem's button()'s effectiveAppearance()
		set nm to (ap's bestMatchFromAppearancesWithNames:{current application's NSAppearanceNameAqua, current application's NSAppearanceNameDarkAqua}) as text
		return nm contains "Dark"
	on error
		return my isDark()
	end try
end menuBarIsDark

-- one bar per visible agent, in menu order; fill = remaining in that agent's widest window
on barsImage(styleName, dk)
	set visibleAgents to my presentAgents()
	set n to count of visibleAgents
	set colored to my iconColored()
	if styleName is "vbars" then
		set img to current application's NSImage's alloc()'s initWithSize:{(6 * n + 1), 16}
	else
		set img to current application's NSImage's alloc()'s initWithSize:{20, 16}
	end if
	set topY to (16 + (5 * n - 2)) / 2 - 3 -- centres 1–3 horizontal bars
	img's lockFocus()
	repeat with i from 1 to n
		set idx to my lowestIndex(item i of visibleAgents)
		set v to -1
		if idx > 0 then set v to |remaining| of item idx of usageRows
		if styleName is "vbars" then
			set bx to 1 + (i - 1) * 6
			set trackRect to {{bx, 1}, {4, 14}}
			set fh to 14 * v / 100
			if v > 0 and fh < 1.5 then set fh to 1.5
			set fillRect to {{bx, 1}, {4, fh}}
			set rad to 1.5
		else
			set barY to topY - (i - 1) * 5
			set trackRect to {{1, barY}, {18, 3}}
			set fw to 18 * v / 100
			if v > 0 and fw < 1.5 then set fw to 1.5
			set fillRect to {{1, barY}, {fw, 3}}
			set rad to 1.5
		end if
		if colored then
			(my toneFor("track", dk))'s setFill()
		else
			(current application's NSColor's colorWithWhite:0 alpha:0.3)'s setFill()
		end if
		(current application's NSBezierPath's bezierPathWithRoundedRect:trackRect xRadius:rad yRadius:rad)'s fill()
		if v > 0 then
			if colored then
				(my toneFor(item i of visibleAgents, dk))'s setFill()
			else
				(current application's NSColor's colorWithWhite:0 alpha:1)'s setFill()
			end if
			(current application's NSBezierPath's bezierPathWithRoundedRect:fillRect xRadius:rad yRadius:rad)'s fill()
		end if
	end repeat
	img's unlockFocus()
	img's setTemplate:(not colored) -- monochrome: the menu bar tints it like system icons
	return img
end barsImage

-- "● 43%" or "● −8%" for the lowest representative value overall or for one agent.
on percentTitle(styleName, dk)
	set {idx, deltaValue} to my percentSelection(styleName, my paceDeltaEnabled())
	set s to current application's NSMutableAttributedString's alloc()'s init()
	set numFont to current application's NSFont's monospacedDigitSystemFontOfSize:12 weight:(current application's NSFontWeightSemibold)
	set kFont to current application's NSFontAttributeName
	set kColor to current application's NSForegroundColorAttributeName
	set numAttrs to current application's NSMutableDictionary's dictionaryWithObject:numFont forKey:kFont
	if idx = 0 then
		set glyph to "◌"
		set glyphColor to current application's NSColor's secondaryLabelColor()
		set num to " –"
	else
		set r to item idx of usageRows
		set stv to |state| of r
		set glyph to "●"
		set glyphColor to my toneFor(|key| of r, dk)
		set colored to my iconColored()
		if deltaValue is not missing value then
			set num to " " & my deltaText(deltaValue)
			-- tint on the rounded value so "0%" is never coloured as behind pace
			if colored and (round deltaValue rounding as taught in school) < 0 then
				set numTone to "warnT"
				if (|remaining| of r) ≤ 5 then set numTone to "critT"
				numAttrs's setObject:(my toneFor(numTone, dk)) forKey:kColor
			end if
		else
			if stv is "warn" or stv is "crit" then
				set glyph to "▲"
				set glyphColor to my toneFor(stv, dk)
			end if
			set num to " " & my pctText(|remaining| of r)
		end if
		if not colored then set glyphColor to current application's NSColor's labelColor()
	end if
	set g to current application's NSAttributedString's alloc()'s initWithString:glyph attributes:(current application's NSDictionary's dictionaryWithObjects:{current application's NSFont's systemFontOfSize:10, glyphColor} forKeys:{kFont, kColor})
	set n to current application's NSAttributedString's alloc()'s initWithString:num attributes:numAttrs
	s's appendAttributedString:g
	s's appendAttributedString:n
	return s
end percentTitle

on barsTooltip()
	set parts to {}
	repeat with nm in my presentAgents()
		set idx to my lowestIndex(contents of nm)
		if idx > 0 then
			set end of parts to (contents of nm) & " " & my pctText(|remaining| of item idx of usageRows) & " " & my tr("remaining")
		else
			set end of parts to (contents of nm) & " –"
		end if
	end repeat
	return ((current application's NSArray's arrayWithArray:parts)'s componentsJoinedByString:" · ") as text
end barsTooltip

on titleTooltip(styleName)
	if (my supportsPaceDelta(styleName)) and (my paceDeltaEnabled()) then
		set {idx, deltaValue} to my percentSelection(styleName, true)
		if idx > 0 then
			set r to item idx of usageRows
			if deltaValue is not missing value then return (|agent| of r) & " " & my deltaDescription(deltaValue)
			return (|agent| of r) & " " & my pctText(|remaining| of r) & " " & my tr("remaining")
		end if
	end if
	return my barsTooltip()
end titleTooltip

on refreshTitle:sender
	if statusItem is missing value then return
	set styleName to my iconStyle()
	set dk to my menuBarIsDark()
	set btn to statusItem's button()
	if styleName is "vbars" or styleName is "hbars" then
		btn's setAttributedTitle:(current application's NSAttributedString's alloc()'s initWithString:"")
		btn's setImage:(my barsImage(styleName, dk))
		btn's setImagePosition:(current application's NSImageOnly)
	else
		btn's setImage:(missing value)
		btn's setAttributedTitle:(my percentTitle(styleName, dk))
	end if
	btn's setToolTip:(my titleTooltip(styleName))
end refreshTitle:

on chooseStyle:sender
	my setPref("iconStyle", (sender's representedObject()) as text)
	my refreshTitle:(missing value)
end chooseStyle:

on toggleColor:sender
	my setPref("iconColor", not (my iconColored()))
	my refreshTitle:(missing value)
end toggleColor:

-- Turning it off hides the figures at once. The collector reads the same pref.
on toggleCosts:sender
	set turnOn to not (my costsEnabled())
	my setPref("costAnalysis", turnOn)
	if turnOn then my fetchAgain()
end toggleCosts:

on toggleAutoStart:sender
	set turnOn to not (my autoStartEnabled())
	my setPref("autoStartClaude", turnOn)
	if turnOn then my fetchAgain()
end toggleAutoStart:

-- A running fetch may have skipped what was just turned on. Then run another after it.
on fetchAgain()
	set wasQueued to refetchWanted
	my pollFetch()
	if wasQueued and not refetchWanted then return -- the queued fetch has just started
	if not (my startFetch()) then set refetchWanted to true
end fetchAgain

-- Switching an agent off hides it at once, and the collector stops reading it.
on toggleAgent:sender
	set agentName to item (((sender's tag()) as integer) + 1) of AGENTS
	set turnOn to ((sender's state()) as integer) is 1
	set hiddenNames to {}
	repeat with nm in my hiddenAgents()
		if (contents of nm) is not agentName then set end of hiddenNames to contents of nm
	end repeat
	if not turnOn then set end of hiddenNames to agentName
	if hiddenOverride is not missing value then
		set hiddenOverride to hiddenNames
	else
		my setPref("hiddenAgents", hiddenNames)
	end if
	my rearrange()
	if turnOn then my fetchAgain()
	if menuOpen then my rebuildMenu()
end toggleAgent:

-- A real checkbox, so that several can be changed without closing the menu.
on agentCheckbox(agentName)
	repeat with i from 1 to count of AGENTS
		if item i of AGENTS is agentName then set tagValue to i - 1
	end repeat
	set v to current application's NSView's alloc()'s initWithFrame:{{0, 0}, {200, 24}}
	set box to current application's NSButton's checkboxWithTitle:agentName target:me action:"toggleAgent:"
	box's setFrame:{{padX + CHECK_W, 3}, {200 - 2 * padX - CHECK_W, 18}}
	box's setTag:tagValue
	set isOn to agentName is not in absentAgents and agentName is not in my hiddenAgents()
	if isOn then
		box's setState:(current application's NSControlStateValueOn)
	else
		box's setState:(current application's NSControlStateValueOff)
	end if
	box's setEnabled:(agentName is not in absentAgents)
	v's addSubview:box
	return v
end agentCheckbox

on chooseRefreshRate:sender
	set chosen to (round ((sender's doubleValue()) as real)) as integer
	if stepOverride is not missing value then
		set stepOverride to chosen
	else
		my setPref("refreshStep", chosen)
	end if
	((sender's superview())'s viewWithTag:1)'s setStringValue:(my rateText())
	sender's setAccessibilityValueDescription:(my rateText())
end chooseRefreshRate:

on rateText()
	set txt to current application's NSString's stringWithString:(my tr("rate_values"))
	set txt to txt's stringByReplacingOccurrencesOfString:"%1" withString:((round (OPEN_COOLDOWN * (my refreshScale()))) as text)
	return (txt's stringByReplacingOccurrencesOfString:"%2" withString:((round (REFRESH_INTERVAL * (my refreshScale()))) as text)) as text
end rateText

-- Title and current values above the slider, indented like the menu's own items.
on refreshRateView()
	set v to my mkView(50)
	set leftX to padX
	if my costsEnabled() then set leftX to padX + CHECK_W -- its check mark indents the whole menu
	set innerW to W - leftX - padX
	set lastStep to (count of REFRESH_SCALES) - 1
	set sec to current application's NSColor's secondaryLabelColor()
	set reg to current application's NSFontWeightRegular
	set alignL to current application's NSTextAlignmentLeft
	set alignR to current application's NSTextAlignmentRight
	my mkLabel(v, my tr("refresh_rate"), 13, reg, current application's NSColor's labelColor(), leftX, 29, 110, 18, alignL, false)
	set valueLabel to my mkLabel(v, my rateText(), 11, reg, sec, leftX + 90, 30, innerW - 90, 15, alignR, true)
	valueLabel's setTag:1
	my mkLabel(v, "½×", 11, reg, sec, leftX, 10, 24, 15, alignL, false)
	my mkLabel(v, "2×", 11, reg, sec, W - padX - 24, 10, 24, 15, alignR, false)
	set s to current application's NSSlider's alloc()'s initWithFrame:{{leftX + 26, 7}, {innerW - 52, 22}}
	s's setControlSize:(current application's NSControlSizeSmall)
	s's setMinValue:0
	s's setMaxValue:lastStep
	s's setNumberOfTickMarks:(lastStep + 1)
	s's setAllowsTickMarkValuesOnly:true
	s's setDoubleValue:(my refreshStep())
	s's setTarget:me
	s's setAction:"chooseRefreshRate:"
	s's setToolTip:(my tr("rate_tip"))
	s's setAccessibilityLabel:(my tr("refresh_rate"))
	s's setAccessibilityValueDescription:(my rateText())
	-- The system's tick marks are faint dots, so draw clearer ones below the track.
	-- The knob's centre stops 5 pt short of each end.
	repeat with i from 0 to lastStep
		set tickH to 5
		if i is DEFAULT_STEP then set tickH to 8 -- the default stands out
		my mkRect(v, sec, leftX + 30 + i * (innerW - 62) / lastStep, 9 - tickH, 2, tickH, 1)
	end repeat
	v's addSubview:s
	return v
end refreshRateView

on togglePaceDelta:sender
	if not (my supportsPaceDelta(my iconStyle())) then return
	my setPref("paceDelta", not (my paceDeltaEnabled()))
	my refreshTitle:(missing value)
end togglePaceDelta:

on chooseLanguage:sender
	my setPref("language", (sender's representedObject()) as text)
	my refreshTitle:(missing value)
end chooseLanguage:

on addChoice(m, ttl, act, val, isOn)
	set mi to current application's NSMenuItem's alloc()'s initWithTitle:ttl action:act keyEquivalent:""
	mi's setTarget:me
	mi's setRepresentedObject:val
	if isOn then mi's setState:(current application's NSControlStateValueOn)
	m's addItem:mi
	return mi
end addChoice

on languageMenuItem()
	set ttl to my tr("language")
	set m to current application's NSMenu's alloc()'s initWithTitle:ttl
	m's setAutoenablesItems:false
	set chosen to my languageChoice()
	repeat with choiceName in LANGUAGE_CHOICES
		set choiceKey to contents of choiceName
		my addChoice(m, my tr("language_" & choiceKey), "chooseLanguage:", choiceKey, choiceKey is chosen)
	end repeat
	set parentItem to current application's NSMenuItem's alloc()'s initWithTitle:ttl action:(missing value) keyEquivalent:""
	parentItem's setSubmenu:m
	return parentItem
end languageMenuItem

on iconMenuItem()
	set styleName to my iconStyle()
	set ttl to my tr("icon")
	set m to current application's NSMenu's alloc()'s initWithTitle:ttl
	m's setAutoenablesItems:false
	repeat with styleChoice in ICON_STYLES
		set styleKey to contents of styleChoice
		my addChoice(m, my tr(styleKey), "chooseStyle:", styleKey, styleKey is styleName)
	end repeat
	m's addItem:(current application's NSMenuItem's separatorItem())
	my addChoice(m, my tr("color_icon"), "toggleColor:", missing value, my iconColored())
	set paceItem to my addChoice(m, my tr("pace_delta"), "togglePaceDelta:", "paceDelta", my paceDeltaEnabled())
	paceItem's setEnabled:(my supportsPaceDelta(styleName))
	m's addItem:(current application's NSMenuItem's separatorItem())
	set hdr to current application's NSMenuItem's alloc()'s initWithTitle:(my tr("agent_to_show")) action:(missing value) keyEquivalent:""
	hdr's setEnabled:false
	m's addItem:hdr
	repeat with nm in my agentOrder()
		my addViewItem(m, my agentCheckbox(contents of nm))
	end repeat
	set parentItem to current application's NSMenuItem's alloc()'s initWithTitle:ttl action:(missing value) keyEquivalent:""
	parentItem's setSubmenu:m
	return parentItem
end iconMenuItem

-- Preview of all icon styles, including the two pace variants (tools/preview.applescript).
on renderIcons(outPath)
	set canvasView to current application's NSView's alloc()'s initWithFrame:{{0, 0}, {440, 124}}
	set rowY to 94
	repeat with variant in {{true, false}, {true, true}, {false, false}, {false, true}}
		set colorOverride to item 1 of variant
		set dk to item 2 of variant
		if dk then
			set bg to my rgb({30, 30, 32}, 1)
			set ap to current application's NSAppearance's appearanceNamed:(current application's NSAppearanceNameDarkAqua)
		else
			set bg to my rgb({236, 236, 238}, 1)
			set ap to current application's NSAppearance's appearanceNamed:(current application's NSAppearanceNameAqua)
		end if
		set strip to my mkRect(canvasView, bg, 0, rowY - 4, 440, 28, 0)
		set x to 12
		repeat with iconVariant in {{"vbars", false}, {"hbars", false}, {"lowest", false}, {"agent", false}, {"lowest", true}, {"agent", true}}
			set {styleName, paceDeltaOverride} to contents of iconVariant
			if styleName is "vbars" or styleName is "hbars" then
				set iv to current application's NSImageView's alloc()'s initWithFrame:{{x, rowY}, {22, 20}}
				iv's setAppearance:ap
				iv's setImage:(my barsImage(styleName, dk))
				canvasView's addSubview:iv
				set x to x + 60
			else
				set tf to current application's NSTextField's labelWithString:""
				tf's setAppearance:ap
				tf's setAttributedStringValue:(my percentTitle(styleName, dk))
				tf's setFrame:{{x, rowY + 2}, {70, 17}}
				canvasView's addSubview:tf
				set x to x + 76
			end if
		end repeat
		set rowY to rowY - 30
	end repeat
	set colorOverride to missing value
	set paceDeltaOverride to missing value
	return my writePNG(canvasView, outPath)
end renderIcons

-- ---------------------------------------------------------------- menu

on setupItem:sender
	set statusItem to current application's NSStatusBar's systemStatusBar()'s statusItemWithLength:(current application's NSVariableStatusItemLength)
	statusItem's button()'s setTitle:"◌ –"
	set theMenu to current application's NSMenu's alloc()'s init()
	theMenu's setAutoenablesItems:false
	theMenu's setDelegate:me
	statusItem's setMenu:theMenu
	my reloadIfChanged()
	my buildMenu()
end setupItem:

on isSettingsMenu(aMenu)
	if aMenu is missing value or settingsMenu is missing value then return false
	return (aMenu's isEqual:settingsMenu) as boolean
end isSettingsMenu

on menuWillOpen:aMenu
	if my isSettingsMenu(aMenu) then
		set settingsOpen to true
		return
	end if
	set settingsOpen to false
	set menuOpen to true
	my pollFetch()
	my reloadIfChanged()
	my startScheduledFetch(OPEN_COOLDOWN * (my refreshScale()), false)
	set draggedAgent to ""
	set pointerDown to true -- the click that opened the menu may still be held
	my prepareMenu:(missing value)
	my startDragTimer(0.05)
	-- idle does not run while the menu tracks; poll the cache in common modes instead
	set openTimer to current application's NSTimer's timerWithTimeInterval:1 target:me selector:"pollWhileOpen:" userInfo:(missing value) repeats:true
	current application's NSRunLoop's mainRunLoop()'s addTimer:openTimer forMode:(current application's NSRunLoopCommonModes)
end menuWillOpen:

on menuDidClose:aMenu
	if my isSettingsMenu(aMenu) then
		set settingsOpen to false
		return
	end if
	set settingsOpen to false
	set menuOpen to false
	my stopDragTimer()
	if draggedAgent is not "" then
		my endDrag()
		set builtState to missing value -- the drag dimmed a panel
	end if
	if openTimer is not missing value then
		openTimer's invalidate()
		set openTimer to missing value
	end if
end menuDidClose:

on pollWhileOpen:aTimer
	if menuOpen then my serviceRefresh()
end pollWhileOpen:

on groupedNumber(amount, places)
	set fmt to current application's NSNumberFormatter's new()
	fmt's setLocale:(current application's NSLocale's localeWithLocaleIdentifier:"en_US")
	fmt's setNumberStyle:(current application's NSNumberFormatterDecimalStyle)
	fmt's setUsesGroupingSeparator:true
	fmt's setMinimumFractionDigits:places
	fmt's setMaximumFractionDigits:places
	return (fmt's stringFromNumber:amount) as text
end groupedNumber

on usdText(amount)
	if not my numberInRange(amount, 0, 1.0E+12) then return "–"
	return "$" & my groupedNumber(amount, 2)
end usdText

-- Shorten a formatted figure to three digits and a unit: ≥$1,234,567.89 → ≥$1.23M.
-- Digits are cut, not rounded, so "≥" stays true. Figures below 10,000 stay exact.
on compactFigure(txt)
	set prefixText to ""
	repeat while txt is not "" and "0123456789" does not contain (character 1 of txt)
		set prefixText to prefixText & character 1 of txt
		if (count of txt) = 1 then return prefixText
		set txt to text 2 thru -1 of txt
	end repeat
	set digitText to ""
	repeat with ch in characters of txt
		if contents of ch is "." then exit repeat
		if contents of ch is not "," then set digitText to digitText & ch
	end repeat
	set digitCount to count of digitText
	if digitCount < 5 then return prefixText & txt
	set unitIndex to (digitCount - 1) div 3
	if unitIndex > 4 then return prefixText & "999T+"
	set leadCount to digitCount - 3 * unitIndex
	set shortText to text 1 thru leadCount of digitText
	if leadCount < 3 then set shortText to shortText & "." & text (leadCount + 1) thru 3 of digitText
	return prefixText & shortText & item unitIndex of {"K", "M", "B", "T"}
end compactFigure

on costParts(r)
	if not (my costsEnabled()) then return {"", "", ""}
	try
		if |calculating| of r is true then return {"", "", my tr("calculating")}
		set apiText to my usdText(|api_usd| of r)
		if |lower_bound| of r is true and apiText is not "–" then set apiText to "≥" & apiText
		return {apiText, "/", my usdText(|subscription_usd| of r)}
	end try
	return {"", "", ""} -- legacy quota-only cache
end costParts

-- The header may be attached to a 5h row. Only the weekly row governs the multiple.
on multipleReset(agentName)
	set nowE to my nowEpoch()
	repeat with r in usageRows
		if |agent| of r is agentName and |label| of r is "7d" and |state| of r is not "error" and (agentName is not "Agy" or |group| of r is "agy Gemini") then
			set resetE to |reset| of r
			if resetE > nowE and resetE > updatedEpoch and resetE ≤ updatedEpoch + 604800 and not (|reset_expired| of r) and |remaining| of r ≥ 0 and |remaining| of r < 98 then return resetE
		end if
	end repeat
	return 0
end multipleReset

on multipleDisplay(r)
	set omitted to {"", ""}
	try
		if |calculating| of r then return omitted
		set apiUSD to |api_usd| of r
		set subUSD to |subscription_usd| of r
		if not my numberInRange(apiUSD, 0, 1.0E+12) or not my numberInRange(subUSD, 0, 1.0E+12) or subUSD ≤ 0 then return omitted
		-- Decimal division avoids losing a tenth at exact boundaries such as 2.3.
		set numerator to current application's NSDecimalNumber's decimalNumberWithString:((current application's NSNumber's numberWithDouble:apiUSD)'s stringValue())
		set denominator to current application's NSDecimalNumber's decimalNumberWithString:((current application's NSNumber's numberWithDouble:subUSD)'s stringValue())
		set truncateTenths to current application's NSDecimalNumberHandler's decimalNumberHandlerWithRoundingMode:(current application's NSRoundDown) scale:1 raiseOnExactness:false raiseOnOverflow:false raiseOnUnderflow:false raiseOnDivideByZero:false
		set quotient to numerator's decimalNumberByDividingBy:denominator withBehavior:truncateTenths
		set multipleText to "x" & my groupedNumber(quotient, 1)
		set tintKey to "multipleGreen"
		if apiUSD < subUSD then set tintKey to "critT"
		if |lower_bound| of r then
			set multipleText to "≥" & multipleText
			if apiUSD < subUSD then set tintKey to "secondary"
		end if
		return {multipleText, tintKey}
	end try
	return omitted
end multipleDisplay

-- Measure the same padded NSTextField frames that mkLabel renders.
on fieldWidth(probe, txt, labelFont)
	if txt is "" then return 0
	probe's setStringValue:txt
	probe's setFont:labelFont
	probe's sizeToFit()
	return my rectW(probe's frame())
end fieldWidth

on columnWidths(headers, probe, fontSize)
	set regularFont to current application's NSFont's monospacedDigitSystemFontOfSize:fontSize weight:(current application's NSFontWeightMedium)
	set ratioFont to current application's NSFont's monospacedDigitSystemFontOfSize:fontSize weight:(current application's NSFontWeightSemibold)
	set widths to {0, 0, 0, 0}
	set pendingW to 0
	repeat with hdr in headers
		set parts to |figures| of hdr
		if item 2 of parts is "" then
			-- Calculating spans the dollar columns and ends at the subscription edge.
			set textW to my fieldWidth(probe, item 3 of parts, regularFont)
			if textW > pendingW then set pendingW to textW
		else
			repeat with i from 1 to 4
				set labelFont to regularFont
				if i is 4 then set labelFont to ratioFont
				set textW to my fieldWidth(probe, item i of parts, labelFont)
				if textW > item i of widths then set item i of widths to textW
			end repeat
		end if
	end repeat
	set {apiW, slashW, subW, ratioW} to widths
	set dollarW to apiW + slashW + subW
	if pendingW > dollarW then set dollarW to pendingW
	return {widths, dollarW + ratioW}
end columnWidths

-- Format each visible header once. Pick a single size and line for the whole menu.
on headerLayout()
	set probe to my newLabel("")
	-- Match the centred badge field's AppKit padding when measuring it.
	set badgeProbe to my newLabel("")
	badgeProbe's setAlignment:(current application's NSTextAlignmentCenter)
	set nameFont to current application's NSFont's systemFontOfSize:13 weight:(current application's NSFontWeightSemibold)
	set planFont to current application's NSFont's systemFontOfSize:11 weight:(current application's NSFontWeightMedium)
	set headers to {}
	set compactHeaders to {}
	set lastAgent to ""
	set availableW to W - 2 * ROW_X
	repeat with r in usageRows
		set ag to |agent| of r
		if ag is not lastAgent then
			set lastAgent to ag
			set {apiText, slashText, subText} to my costParts(contents of r)
			set ratioText to ""
			set tintKey to ""
			if slashText is not "" then
				set expiresAt to my multipleReset(ag)
				if expiresAt > 0 then
					set {ratioText, tintKey} to my multipleDisplay(contents of r)
					if ratioText is not "" and (nextMultipleReset is 0 or expiresAt < nextMultipleReset) then set nextMultipleReset to expiresAt
				end if
			end if
			set planName to |plan| of ((contents of r) & {|plan|:""})
			set nameW to my fieldWidth(probe, ag, nameFont)
			set badgeW to 0
			if planName is not "" then set badgeW to (my fieldWidth(badgeProbe, planName, planFont)) + 6
			set room to W - ROW_X - (ROW_X + 18 + nameW + badgeW) - 6
			if room < availableW then set availableW to room
			set fullFigures to {apiText, slashText, subText, ratioText}
			set shortFigures to fullFigures
			if slashText is not "" then set shortFigures to {my compactFigure(apiText), slashText, my compactFigure(subText), my compactFigure(ratioText)}
			set hdr to {|nameWidth|:nameW, |badgeWidth|:badgeW, |plan|:planName, |fullFigures|:fullFigures, |ratioTone|:tintKey}
			set end of headers to hdr & {|figures|:fullFigures}
			set end of compactHeaders to hdr & {|figures|:shortFigures}
		end if
	end repeat
	-- Beside the badges first, then on a second line. Shorten large figures before
	-- moving them, and never go below 10 pt.
	set secondLine to missing value
	repeat with candidate in {headers, compactHeaders}
		repeat with sz in {12, 11, 10.5, 10}
			set fontSize to contents of sz
			set {widths, blockW} to my columnWidths(contents of candidate, probe, fontSize)
			if blockW is 0 or blockW ≤ availableW then return {contents of candidate, widths, fontSize, blockW, 0}
			if secondLine is missing value and blockW ≤ W - 2 * ROW_X then set secondLine to {contents of candidate, widths, fontSize, blockW, 21}
		end repeat
	end repeat
	if secondLine is not missing value then return secondLine
	return {compactHeaders, widths, fontSize, blockW, 21}
end headerLayout

on agentHeader(r, hdr, widths, fontSize, blockW, extraH)
	set parts to |figures| of hdr
	set hasCosts to item 3 of parts is not ""
	set separateAge to hasCosts or (|badgeWidth| of hdr) > 0
	set ageH to 0
	if separateAge and my ageText(r) is not "" then set ageH to 15
	set nameY to ageH + extraH
	set v to my mkView(26 + nameY)
	set innerW to W - ROW_X * 2
	set lab to current application's NSColor's labelColor()
	set sec to current application's NSColor's secondaryLabelColor()
	set alignR to current application's NSTextAlignmentRight
	set wMed to current application's NSFontWeightMedium
	set wSemi to current application's NSFontWeightSemibold
	my mkRect(v, my tone(|key| of r), ROW_X, nameY + 9, 8, 8, 4)
	set nameField to my mkLabel(v, |agent| of r, 13, wSemi, lab, ROW_X + 14, nameY + 4, |nameWidth| of hdr, 17, current application's NSTextAlignmentLeft, false)
	set baselineY to nameY + 21 - ((nameField's firstBaselineOffsetFromTop()) as real)
	set badgeX to ROW_X + 18 + (|nameWidth| of hdr)
	set badgeW to |badgeWidth| of hdr
	if badgeW > 0 then
		if badgeW > W - ROW_X - badgeX then set badgeW to W - ROW_X - badgeX
		set badge to my mkRect(v, current application's NSColor's clearColor(), badgeX, nameY + 4, badgeW, 17, 4)
		badge's setBorderColor:sec
		badge's setBorderWidth:0.8
		set planField to my mkLabel(v, |plan| of hdr, 11, wMed, lab, badgeX + 3, nameY + 6, badgeW - 6, 14, current application's NSTextAlignmentCenter, false)
		set planY to my alignBaseline(planField, badgeX + 3, baselineY)
		badge's setFrameOrigin:{badgeX, planY - 2}
		planField's setToolTip:(|plan| of hdr)
	end if
	set ageY to 5
	if separateAge then set ageY to 0
	if hasCosts then
		set fullParts to |fullFigures| of hdr
		set tipText to item 3 of fullParts
		if item 2 of fullParts is not "" then set tipText to item 1 of fullParts & " / " & tipText
		if item 4 of fullParts is not "" then set tipText to tipText & " " & item 4 of fullParts
		set tipText to tipText & linefeed & my tr("cost_tip")
		set edgeX to W - ROW_X
		repeat with i from 4 to 1 by -1
			set colW to item i of widths
			if item i of parts is not "" then
				set wt to wMed
				set col to lab
				if i is 4 then
					set wt to wSemi
					set col to my tone(|ratioTone| of hdr)
				else if item 2 of parts is "" then
					set colW to blockW - (item 4 of widths)
				end if
				set fieldView to my mkLabel(v, item i of parts, fontSize, wt, col, edgeX - colW, ageH + 5, colW, 16, alignR, true)
				my alignBaseline(fieldView, edgeX - colW, baselineY - extraH)
				fieldView's setToolTip:tipText
			end if
			set edgeX to edgeX - colW
		end repeat
	end if
	set tf to my mkLabel(v, "", 11, current application's NSFontWeightRegular, sec, ROW_X + 80, ageY, innerW - 80, 14, alignR, true)
	if separateAge and ageH is 0 then tf's setHidden:true
	set end of ageLabels to {tf, r, separateAge, ageH > 0}
	return v
end agentHeader

on menuBusy()
	return settingsOpen or pressedAgent is not "" or draggedAgent is not ""
end menuBusy

on rebuildMenu()
	if my menuBusy() then
		set rebuildWanted to true
	else
		my buildMenu()
	end if
end rebuildMenu

on settingsMenuItem()
	set ttl to my tr("settings")
	set m to current application's NSMenu's alloc()'s initWithTitle:ttl
	m's setAutoenablesItems:false
	m's setDelegate:me
	m's addItem:(my iconMenuItem())
	my addChoice(m, my tr("cost_analysis"), "toggleCosts:", "costAnalysis", my costsEnabled())
	my addChoice(m, my tr("auto_start"), "toggleAutoStart:", "autoStartClaude", my autoStartEnabled())
	m's addItem:(my languageMenuItem())
	my addViewItem(m, my refreshRateView())
	set settingsMenu to m
	set parentItem to current application's NSMenuItem's alloc()'s initWithTitle:ttl action:(missing value) keyEquivalent:""
	parentItem's setSubmenu:m
	return parentItem
end settingsMenuItem

-- Preferences and flags that change the menu's items. New rows clear builtState instead.
on menuState()
	set hasFooter to updatedEpoch > 0 or cacheReadFailed or fetchInFlight or fetchIssue is not ""
	return {my isDark(), my uiLanguage(), my languageChoice(), my iconStyle(), my iconColored(), my paceDeltaEnabled(), my costsEnabled(), my autoStartEnabled(), my refreshStep(), my agentOrder(), my hiddenAgents(), hasFooter, fetchInFlight and usageRows is {}}
end menuState

-- Building takes about 15 times as long as updating the times, so keep a menu that is still right.
on prepareMenu:sender
	if rebuildWanted or builtState is missing value or builtState is not my menuState() then
		my buildMenu()
	else
		my updateMenuTiming()
	end if
end prepareMenu:

on buildMenu()
	set rebuildWanted to false
	set builtState to my menuState()
	set curDark to my isDark()
	set nextMultipleReset to 0
	theMenu's removeAllItems()
	set agentSections to {}
	set ageLabels to {}
	set resetLabels to {}
	set footerItem to missing value
	set alignL to current application's NSTextAlignmentLeft
	set alignR to current application's NSTextAlignmentRight
	set sec to current application's NSColor's secondaryLabelColor()
	set lab to current application's NSColor's labelColor()
	set wSemi to current application's NSFontWeightSemibold
	set wMed to current application's NSFontWeightMedium
	set wReg to current application's NSFontWeightRegular
	set innerW to W - padX * 2

	if (count of usageRows) = 0 then
		set v to my mkView(30)
		set emptyKey to "loading"
		if updatedEpoch > 0 then
			set emptyKey to "no_data"
			if my shownAgents() is {} then
				set emptyKey to "no_agents_shown"
			else if my presentAgents() is {} then
				set emptyKey to "no_supported_cli"
			else if fetchInFlight then
				set emptyKey to "loading"
			end if
		end if
		my mkLabel(v, my tr(emptyKey), 13, wReg, sec, padX, 6, innerW, 18, alignL, false)
		my addViewItem(theMenu, v)
	else
		-- hero: absolute remaining among widest windows, overall or for the selected agent
		set hero to my heroIndex()
		set idx to item 1 of hero
		if idx > 0 then
			set r to item idx of usageRows
			set stv to |state| of r
			set v to my mkView(88)
			my mkLabel(v, item 2 of hero, 11, wReg, sec, padX, 66, 150, 14, alignL, false)
			if stv is "warn" or stv is "crit" then
				set pillText to my tr(stv)
				my mkLabel(v, pillText, 11, wSemi, my stateText(stv), W - padX - 150, 66, 150, 14, alignR, false)
			end if
			set big to my mkLabel(v, my pctText(|remaining| of r), 36, wSemi, my stateText(stv), padX - 2, 20, 140, 44, alignL, true)
			big's sizeToFit()
			set bw to my rectW(big's frame())
			set besideX to padX + bw
			set besideField to my mkLabel(v, my tr("remaining"), 13, wMed, sec, besideX, 24, 40, 17, alignL, false)
			set besideW to (besideField's intrinsicContentSize())'s width as real
			-- small signed pace delta above the "left" label (only when the window has a pace)
			set heroPace to |pace| of r
			if heroPace ≥ 0 then
				set heroDelta to (|remaining| of r) - heroPace
				set deltaCol to sec
				if (round heroDelta rounding as taught in school) < 0 then set deltaCol to my toneFor("warnT", curDark)
				set besideField to my mkLabel(v, my deltaText(heroDelta), 11, wSemi, deltaCol, besideX, 40, 50, 14, alignL, true)
				set deltaW to (besideField's intrinsicContentSize())'s width as real
				if deltaW > besideW then set besideW to deltaW
			end if
			set whoX to besideX + besideW + 4
			set who to (|agent| of r)
			if (|sub| of r) is not "" then set who to who & " " & (|sub| of r)
			my mkRect(v, my tone(|key| of r), W - padX - 8, 47, 8, 8, 4)
			my mkLabel(v, who & " · " & my windowText(|label| of r), 13, wMed, lab, whoX, 42, W - padX - 12 - whoX, 17, alignR, false)
			set tf to my mkLabel(v, "", 11, wReg, sec, whoX, 26, W - padX - whoX, 14, alignR, true)
			set end of resetLabels to {tf, r}
			my mkBar(v, padX, 8, innerW, 10, |remaining| of r, |pace| of r, |key| of r, stv)
			my addViewItem(theMenu, v)
			theMenu's addItem:(current application's NSMenuItem's separatorItem())
		end if

		-- per-agent rows
		set lastAgent to ""
		set lastSub to ""
		set {headers, widths, fontSize, blockW, extraH} to my headerLayout()
		set headerIndex to 0
		set sectionRows to {}
		repeat with r in usageRows
			set ag to (|agent| of r) as text
			set sb to (|sub| of r) as text
			if ag is not lastAgent then
				my addSection(sectionRows, lastAgent)
				set headerIndex to headerIndex + 1
				set sectionRows to {my agentHeader(contents of r, item headerIndex of headers, widths, fontSize, blockW, extraH)}
				set lastAgent to ag
				set lastSub to ""
			end if
			if sb is not "" and sb is not lastSub then
				set v to my mkView(20)
				my mkLabel(v, sb, 11, wMed, sec, ROW_X, 2, W - 2 * ROW_X, 14, alignL, false)
				set end of sectionRows to v
				set lastSub to sb
			end if
			if (|state| of r) is "error" and (|error_detail| of r) is "quota_disabled" then
				-- Nothing is left to use, so draw an empty bar, with the error where the reset time goes.
				set v to my mkView(38)
				my mkLabel(v, my pctText(0), 15, wSemi, my stateText("crit"), ROW_X - 12, 6, 54, 20, alignR, true)
				set cx to ROW_X + 52
				set cw to W - ROW_X - cx
				my mkLabel(v, my windowText(|label| of r), 12, wReg, lab, cx, 18, 60, 16, alignL, false)
				my mkLabel(v, "▲ " & my errorText(r), 11, wReg, my tone("warnT"), cx + 60, 18, cw - 60, 14, alignR, false)
				my mkBar(v, cx, 8, cw, 6, 0, -1, |key| of r, "crit")
				set end of sectionRows to v
			else if (|state| of r) is "error" then
				set v to my mkView(24)
				set errorLabel to my errorText(r)
				set lbl to my windowText(|label| of r)
				if lbl is not "" then set errorLabel to lbl & " · " & errorLabel
				my mkLabel(v, "▲ " & errorLabel, 12, wReg, my tone("warnT"), ROW_X, 4, W - 2 * ROW_X, 16, alignL, false)
				set end of sectionRows to v
			else
				set stv to |state| of r
				set v to my mkView(38)
				my mkLabel(v, my pctText(|remaining| of r), 15, wSemi, my stateText(stv), ROW_X - 12, 6, 54, 20, alignR, true)
				set cx to ROW_X + 52
				set cw to W - ROW_X - cx
				my mkLabel(v, my windowText(|label| of r), 12, wReg, lab, cx, 18, 80, 16, alignL, false)
				set tf to my mkLabel(v, "", 11, wReg, sec, cx + 80, 18, cw - 80, 14, alignR, true)
				set end of resetLabels to {tf, contents of r}
				my mkBar(v, cx, 8, cw, 6, |remaining| of r, |pace| of r, |key| of r, stv)
				set end of sectionRows to v
			end if
		end repeat
		my addSection(sectionRows, lastAgent)
	end if

	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	if updatedEpoch > 0 or cacheReadFailed or fetchInFlight or fetchIssue is not "" then
		set footerItem to current application's NSMenuItem's alloc()'s initWithTitle:"" action:(missing value) keyEquivalent:""
		footerItem's setEnabled:false
		theMenu's addItem:footerItem
	end if
	set refreshItem to current application's NSMenuItem's alloc()'s initWithTitle:(my tr("refresh")) action:"refreshNow:" keyEquivalent:"r"
	refreshItem's setTarget:me
	theMenu's addItem:refreshItem
	theMenu's addItem:(my settingsMenuItem())
	set quitItem to current application's NSMenuItem's alloc()'s initWithTitle:(my tr("quit")) action:"quitNow:" keyEquivalent:"q"
	quitItem's setTarget:me
	theMenu's addItem:quitItem
	-- Last, because a label that has just expired rebuilds the whole menu.
	my updateMenuTiming()
end buildMenu

on updateMenuTiming()
	if nextMultipleReset > 0 and my nowEpoch() ≥ nextMultipleReset then return my rebuildMenu()
	repeat with pair in resetLabels
		set {tf, r} to contents of pair
		set resetLabel to my resetText(r)
		if (tf's stringValue() as text) is not resetLabel then tf's setStringValue:resetLabel
	end repeat
	repeat with pair in ageLabels
		set {tf, r, separateAge, reservedAge} to contents of pair
		set ageLabel to my ageText(r)
		if separateAge and reservedAge is not (ageLabel is not "") then return my rebuildMenu()
		if ageLabel is not "" then set ageLabel to "◷ " & ageLabel
		if (tf's stringValue() as text) is not ageLabel then tf's setStringValue:ageLabel
	end repeat
	if footerItem is not missing value then
		set footerParts to {}
		if updatedEpoch > 0 then set end of footerParts to my tr("updated") & " " & my fmtDate(updatedEpoch, "update_time_format")
		if cacheReadFailed then
			set end of footerParts to my tr("cache_read_failed")
		else if updatedEpoch > 0 then
			set cacheElapsed to my cacheAge()
			if cacheElapsed is missing value then
				set end of footerParts to my tr("cache_time_unknown")
			else if cacheElapsed > my staleLimit() then
				set end of footerParts to my tr("cache_stale")
			end if
		end if
		if fetchInFlight then set end of footerParts to my tr("fetching")
		if fetchIssue is not "" then set end of footerParts to my tr(fetchIssue)
		set footerText to ((current application's NSArray's arrayWithArray:footerParts)'s componentsJoinedByString:" · ") as text
		if (footerItem's title() as text) is not footerText then footerItem's setTitle:footerText
	end if
end updateMenuTiming

-- preview helpers ----------------------------------------------------------

on itemHeight(mi)
	if mi's view() is not missing value then return my rectH(mi's view()'s frame())
	if mi's isSeparatorItem() then return 11
	return 22
end itemHeight

on writePNG(v, outPath)
	set rep to v's bitmapImageRepForCachingDisplayInRect:(v's |bounds|())
	v's cacheDisplayInRect:(v's |bounds|()) toBitmapImageRep:rep
	set png to rep's representationUsingType:(current application's NSBitmapImageFileTypePNG) |properties|:(current application's NSDictionary's dictionary())
	if not ((png's writeToFile:outPath atomically:true) as boolean) then error "Could not write " & outPath
	return outPath
end writePNG

-- Preview (used by tools/preview.applescript): stack every menu view into one PNG.
on renderPreview(outPath, dark)
	set forceDark to dark
	set lastCacheData to missing value
	my reloadIfChanged()
	set theMenu to current application's NSMenu's alloc()'s init()
	my buildMenu()
	set totalH to 12
	repeat with mi in (theMenu's itemArray() as list)
		set totalH to totalH + (my itemHeight(mi))
	end repeat
	set canvasView to current application's NSView's alloc()'s initWithFrame:{{0, 0}, {W, totalH}}
	if dark then
		canvasView's setAppearance:(current application's NSAppearance's appearanceNamed:(current application's NSAppearanceNameDarkAqua))
		set bg to my rgb({43, 43, 45}, 1)
	else
		canvasView's setAppearance:(current application's NSAppearance's appearanceNamed:(current application's NSAppearanceNameAqua))
		set bg to my rgb({245, 245, 246}, 1)
	end if
	my mkRect(canvasView, bg, 0, 0, W, totalH, 10)
	set y to totalH - 6
	repeat with mi in (theMenu's itemArray() as list)
		set y to y - (my itemHeight(mi))
		if mi's view() is not missing value then
			set v to mi's view()
			mi's setView:(missing value)
			canvasView's addSubview:v
			v's setFrameOrigin:{0, y}
		else if mi's isSeparatorItem() then
			my mkRect(canvasView, my tone("track"), 0, y + 5, W, 1, 0)
		else
			set itemTitle to (mi's title()) as text
			set regWeight to current application's NSFontWeightRegular
			set labelCol to current application's NSColor's labelColor()
			set leftAlign to current application's NSTextAlignmentLeft
			my mkLabel(canvasView, itemTitle, 13, regWeight, labelCol, padX, y + 2, W - padX * 2, 18, leftAlign, false)
		end if
	end repeat
	return my writePNG(canvasView, outPath)
end renderPreview

on refreshNow:sender
	my pollFetch()
	my startFetch()
	my reloadIfChanged()
	if menuOpen then my rebuildMenu()
end refreshNow:

on quitNow:sender
	quit
end quitNow:
