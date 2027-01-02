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

on writeCache(cacheFile, jsonText, stamp)
	my writeCacheFile(cacheFile, jsonText, stamp, true)
end writeCache

on writeCacheFile(cacheFile, jsonText, stamp, atomicWrite)
	set jsonString to current application's NSString's stringWithString:jsonText
	set wrote to jsonString's writeToFile:cacheFile atomically:atomicWrite encoding:(current application's NSUTF8StringEncoding) |error|:(missing value)
	if not (wrote as boolean) then error "Could not write test cache"
	set modDate to current application's NSDate's dateWithTimeIntervalSince1970:stamp
	set attrs to current application's NSDictionary's dictionaryWithObject:modDate forKey:(current application's NSFileModificationDate)
	set changed to current application's NSFileManager's defaultManager()'s setAttributes:attrs ofItemAtPath:cacheFile |error|:(missing value)
	if not (changed as boolean) then error "Could not set test cache modification time"
end writeCache

-- Agent rows sit one level deeper, inside their panel's menu item.
on fieldTexts(v)
	set labels to {}
	repeat with childView in (v's subviews() as list)
		if (childView's isKindOfClass:(current application's NSTextField)) as boolean then
			set end of labels to (childView's stringValue()) as text
		else if not ((childView's isKindOfClass:(current application's NSBox)) as boolean) then
			set labels to labels & my fieldTexts(childView)
		end if
	end repeat
	return labels
end fieldTexts

on menuText(ui)
	set labels to {}
	repeat with mi in ((ui's theMenu)'s itemArray() as list)
		set end of labels to (mi's title()) as text
		set v to mi's view()
		if v is not missing value then set labels to labels & my fieldTexts(v)
	end repeat
	set textArray to current application's NSArray's arrayWithArray:labels
	return (textArray's componentsJoinedByString:linefeed) as text
end menuText

on cacheTests(ui)
	set fm to current application's NSFileManager's defaultManager()
	set tempDir to (current application's NSTemporaryDirectory() as text) & "usagebar-ui-" & (current application's NSUUID's UUID()'s UUIDString() as text)
	if not ((fm's createDirectoryAtPath:tempDir withIntermediateDirectories:false attributes:(missing value) |error|:(missing value)) as boolean) then error "Could not create test cache directory"
	set defaultsObj to current application's NSUserDefaults's standardUserDefaults()
	set domainName to current application's NSArgumentDomain
	set originalArgs to defaultsObj's volatileDomainForName:domainName
	try
		set badArgs to originalArgs's mutableCopy()
		badArgs's setObject:"invalid colour preference" forKey:"iconColor"
		defaultsObj's removeVolatileDomainForName:domainName
		defaultsObj's setVolatileDomain:badArgs forName:domainName
		my runCacheTests(ui, tempDir, fm)
	on error errMessage number errNumber
		my cleanCacheTests(ui, fm, tempDir, defaultsObj, domainName, originalArgs)
		error errMessage number errNumber
	end try
	my cleanCacheTests(ui, fm, tempDir, defaultsObj, domainName, originalArgs)
end cacheTests

on cleanCacheTests(ui, fm, tempDir, defaultsObj, domainName, originalArgs)
	ui's menuDidClose:(missing value)
	set runningWorker to ui's fetchTask
	if runningWorker is not missing value then
		if (runningWorker's isRunning()) as boolean then runningWorker's terminate()
		runningWorker's waitUntilExit()
	end if
	fm's removeItemAtPath:tempDir |error|:(missing value)
	defaultsObj's removeVolatileDomainForName:domainName
	defaultsObj's setVolatileDomain:originalArgs forName:domainName
end cleanCacheTests

on testMultiples(ui)
	set normal to {|calculating|:false, |lower_bound|:false, |subscription_usd|:1}
	repeat with example in {{0, false, "x0.0", "critT"}, {0.96, false, "x0.9", "critT"}, {0.9999, false, "x0.9", "critT"}, {1, false, "x1.0", "multipleGreen"}, {1.09, false, "x1.0", "multipleGreen"}, {12345.69, false, "x12,345.6", "multipleGreen"}, {2.3, true, "≥x2.3", "multipleGreen"}, {0.96, true, "≥x0.9", "secondary"}}
		set {apiValue, isBound, expectedText, expectedTone} to contents of example
		set sampleRow to {|api_usd|:apiValue, |lower_bound|:isBound} & normal
		my check("multiple and colour " & expectedText, ui's multipleDisplay(sampleRow), {expectedText, expectedTone})
	end repeat
	my check("ratio uses unrounded prices", ui's multipleDisplay({|api_usd|:138.21, |subscription_usd|:3.10} & normal), {"x44.5", "multipleGreen"})
	repeat with invalidRow in {{|subscription_usd|:0}, {|subscription_usd|:-1}, {|api_usd|:-1}, {|calculating|:true}}
		my check("no multiple without usable costs", ui's multipleDisplay((contents of invalidRow) & {|api_usd|:1} & normal), {"", ""})
	end repeat
	set savedRows to ui's usageRows
	set sample to {|agent|:"Claude", |label|:"7d", |state|:"ok", |reset|:2000, |reset_expired|:false, |remaining|:97.9}
	set shortRow to {|label|:"5h", |remaining|:100} & sample
	set longRow to {|label|:"30d", |remaining|:0, |reset|:5000} & sample
	set ui's usageRows to {shortRow}
	my check("5h cannot enable multiple", ui's multipleReset("Claude"), 0)
	set ui's usageRows to {shortRow, sample, longRow}
	my check("weekly 97.9 shows even with longer window", ui's multipleReset("Claude"), 2000)
	repeat with excluded in {{|remaining|:98}, {|remaining|:100}, {|reset|:0}, {|reset|:1000}, {|reset_expired|:true}}
		set ui's usageRows to {longRow, (contents of excluded) & sample}
		my check("weekly threshold and invalid resets suppress multiple", ui's multipleReset("Claude"), 0)
	end repeat
	set ui's usageRows to {{|agent|:"Agy", |group|:"agy Claude/GPT"} & sample, {|agent|:"Agy", |group|:"agy Gemini", |remaining|:98} & sample}
	my check("only Gemini weekly controls Agy multiple", ui's multipleReset("Agy"), 0)
	set ui's usageRows to savedRows
end testMultiples

on headerField(ui, n, txt)
	set ageField to item 1 of item n of (ui's ageLabels)
	repeat with fieldView in (ageField's superview()'s subviews() as list)
		if (fieldView's isKindOfClass:(current application's NSTextField)) as boolean then
			if (fieldView's stringValue() as text) is txt then return contents of fieldView
		end if
	end repeat
	error "Missing header field " & txt
end headerField

on rightEdge(fieldView)
	return (current application's NSMaxX(fieldView's frame())) as real
end rightEdge

on checkColumns(ui, secondLine, aPlan)
	set expectedEdges to {}
	set examples to {{"Claude", "Pro", "≥$114.39", "$2.82", "≥x40.5"}, {"Codex", aPlan, "$99,999.99", "$100.00", "x999.9"}, {"Agy", "AI Pro", "$144.44", "$3.23", ""}}
	repeat with i from 1 to 3
		set {agentName, planName, apiValue, subValue, multipleValue} to item i of examples
		set nameField to my headerField(ui, i, agentName)
		set planField to my headerField(ui, i, planName)
		set dollarField to my headerField(ui, i, apiValue)
		set slashField to my headerField(ui, i, "/")
		set subField to my headerField(ui, i, subValue)
		set edges to {my rightEdge(dollarField), my rightEdge(slashField), my rightEdge(subField)}
		if i = 1 then set expectedEdges to edges
		my check(agentName & " shared dollar and slash edges", edges, expectedEdges)
		if multipleValue is not "" then
			set multipleField to my headerField(ui, i, multipleValue)
			my check(agentName & " multiple flush right", my rightEdge(multipleField), 317)
			my check(agentName & " figures fit", (current application's NSIntersectsRect(subField's frame(), multipleField's frame())) as boolean, false)
		else
			my check("98% reserves an empty multiple column", (my rightEdge(subField) < 317) and not (my menuText(ui) contains "x44.7"), true)
		end if
		set belowBadge to (current application's NSMaxY(dollarField's frame()) as real) ≤ (current application's NSMinY(planField's frame()) as real)
		my check(agentName & " common line", belowBadge, secondLine)
		my check(agentName & " badge follows name", (current application's NSMinX(planField's frame()) as real) - (my rightEdge(nameField)), 7)
		my check(agentName & " badge avoids figures", (current application's NSIntersectsRect(planField's frame(), dollarField's frame())) as boolean, false)
		set planWidth to ui's rectW(planField's frame())
		planField's sizeToFit()
		my check(agentName & " badge text fits", (ui's rectW(planField's frame())) ≤ planWidth, true)
		set ageField to item 1 of item i of (ui's ageLabels)
		if (ageField's stringValue() as text) is not "" then my check("stale age below figures", (current application's NSMaxY(ageField's frame()) as real) ≤ (current application's NSMinY(dollarField's frame()) as real), true)
	end repeat
end checkColumns

on sectionNames(ui)
	set names to {}
	repeat with pair in ui's agentSections
		set end of names to item 1 of pair
	end repeat
	return names
end sectionNames

-- Order, checkboxes and dragging. Panels get fixed frames, since the menu is not on screen.
on testAgentOrder(ui)
	set savedState to {ui's usageRows, ui's allRows, ui's absentAgents, ui's styleOverride, ui's agentOverride, ui's menuOpen, ui's fetchInFlight, ui's lastFetchStart}
	set sharedFields to {|label|:"7d", |remaining|:50, |reset|:3000, |reset_expired|:false, |age|:0, |state|:"ok", |pace|:-1, |sub|:"", |error|:"", |error_detail|:""}
	set ui's allRows to {{|agent|:"Claude", |group|:"Claude", |key|:"claude"} & sharedFields, {|agent|:"Codex", |group|:"Codex", |key|:"codex"} & sharedFields, {|agent|:"Agy", |group|:"agy Gemini", |key|:"agy"} & sharedFields}
	set ui's absentAgents to {}
	set ui's agentOverride to missing value
	set ui's styleOverride to "agent"
	set ui's orderOverride to {"Agy", "Claude"}
	set ui's hiddenOverride to {}
	my check("missing names follow the saved order", ui's agentOrder(), {"Agy", "Claude", "Codex"})
	ui's rearrange()
	ui's buildMenu()
	my check("panels follow the order", my sectionNames(ui), {"Agy", "Claude", "Codex"})
	my check("the top agent is the reference", {ui's iconAgent(), ui's heroIndex()}, {"Agy", {1, "Top agent"}})

	script dragUI
		property parent : ui
		on sectionFrame(i)
			return {0, 1000 - 100 * i, 320, 100}
		end sectionFrame
	end script
	set ui's menuOpen to true
	set ui's settingsOpen to false
	set ui's pointerDown to true
	dragUI's pointerStep(true, {10, 950}, 0)
	dragUI's pointerStep(true, {10, 950}, 10)
	my check("the click that opened the menu never drags", ui's draggedAgent, "")
	dragUI's pointerStep(false, {10, 950}, 11)
	dragUI's pointerStep(true, {10, 950}, 20)
	dragUI's pointerStep(true, {10, 960}, 21.1)
	my check("no drag before 1.2 seconds", ui's draggedAgent, "")
	set ui's rebuildWanted to false
	ui's rebuildMenu()
	my check("rebuild waits for a press", ui's rebuildWanted, true)
	set ui's rebuildWanted to false
	dragUI's pointerStep(true, {10, 850}, 21.15)
	dragUI's pointerStep(true, {10, 950}, 30)
	my check("leaving the panel cancels the hold", ui's draggedAgent, "")
	dragUI's pointerStep(false, {10, 950}, 31)
	dragUI's pointerStep(true, {10, 950}, 40)
	dragUI's pointerStep(true, {10, 950}, 41.25)
	my check("drag after 1.2 seconds", ui's draggedAgent, "Agy")
	set {agentName, sectionItem} to item 1 of ui's agentSections
	my check("the panel's place in the menu is faded", (sectionItem's view()'s alphaValue()) as real, 0.25)
	set floater to ui's floatingCopy(sectionItem's view())
	my check("the floating copy lets the mouse through and is see-through", {(floater's ignoresMouseEvents()) as boolean, (floater's alphaValue()) as real < 1, (floater's isVisible()) as boolean}, {true, true, false})
	set ui's dragWindow to floater
	set ui's dragGrab to {30, 20}
	ui's followPointer({430, 520})
	set {floatX, floatY} to ui's pointParts(item 1 of ((floater's frame()) as list))
	my check("the floating copy follows the pointer", {floatX, floatY}, {400.0, 500.0})
	set ui's dragWindow to missing value
	my check("actions are off during a drag", ((ui's theMenu's itemWithTitle:"Quit UsageBar")'s isEnabled()) as boolean, false)
	ui's rebuildMenu()
	my check("rebuild waits for the drag", ui's rebuildWanted, true)
	dragUI's pointerStep(true, {10, 860}, 43.1)
	my check("still above the neighbour's middle", my sectionNames(ui), {"Agy", "Claude", "Codex"})
	dragUI's pointerStep(true, {10, 840}, 43.2)
	my check("one place down", my sectionNames(ui), {"Claude", "Agy", "Codex"})
	dragUI's pointerStep(true, {10, 840}, 43.3)
	my check("no flicker while still", my sectionNames(ui), {"Claude", "Agy", "Codex"})
	dragUI's pointerStep(true, {10, 740}, 43.4)
	set menuOrder to {}
	repeat with pair in ui's agentSections
		set {agentName, sectionItem} to contents of pair
		set end of menuOrder to (ui's theMenu's indexOfItem:sectionItem) as integer
	end repeat
	my check("bottom place and menu items in step", {my sectionNames(ui), menuOrder}, {{"Claude", "Codex", "Agy"}, {2, 3, 4}})
	dragUI's pointerStep(false, {10, 740}, 43.5)
	my check("dropping saves the order", {ui's orderOverride, my sectionNames(ui), ui's draggedAgent, ui's iconAgent()}, {{"Claude", "Codex", "Agy"}, {"Claude", "Codex", "Agy"}, "", "Claude"})
	my check("actions are back after the drop", ((ui's theMenu's itemWithTitle:"Quit UsageBar")'s isEnabled()) as boolean, true)
	set ui's settingsOpen to true
	dragUI's pointerStep(true, {10, 950}, 50)
	dragUI's pointerStep(true, {10, 950}, 60)
	my check("no drag under an open Settings submenu", ui's draggedAgent, "")
	dragUI's pointerStep(false, {10, 950}, 61)
	set ui's settingsOpen to false

	-- Checkboxes. A running fetch keeps the test from launching one.
	script runningFetch
		on isRunning()
			return true
		end isRunning
	end script
	set ui's fetchTask to runningFetch
	set ui's lastFetchStart to ui's monotonicTime()
	set ui's fetchInFlight to true
	set checkboxMenu to (ui's iconMenuItem())'s submenu()
	set boxes to {}
	repeat with i from ((checkboxMenu's numberOfItems()) as integer) - 3 to ((checkboxMenu's numberOfItems()) as integer) - 1
		set end of boxes to ((checkboxMenu's itemAtIndex:i)'s view()'s subviews())'s objectAtIndex:0
	end repeat
	set {firstBox, middleBox, lastBox} to boxes
	my check("checkboxes in menu order", {(firstBox's title()) as text, (lastBox's title()) as text, (firstBox's state()) as integer}, {"Claude", "Agy", 1})
	firstBox's setState:0
	ui's toggleAgent:firstBox
	my check("switched off", {ui's hiddenOverride, my sectionNames(ui), ui's iconAgent()}, {{"Claude"}, {"Codex", "Agy"}, "Codex"})
	middleBox's setState:0
	ui's toggleAgent:middleBox
	lastBox's setState:0
	ui's toggleAgent:lastBox
	my check("everything off", {ui's usageRows, ui's iconAgent(), my menuText(ui) contains "No agents switched on in Settings"}, {{}, "", true})
	firstBox's setState:1
	ui's toggleAgent:firstBox
	my check("switched on again", {ui's hiddenOverride, my sectionNames(ui), ui's refetchWanted}, {{"Codex", "Agy"}, {"Claude"}, true})
	set ui's refetchWanted to false
	set ui's fetchTask to missing value
	set ui's hiddenOverride to {"Codex"}
	set ui's orderOverride to {"Claude", "Codex", "Agy"}
	ui's rearrange()
	ui's buildMenu()
	set ui's agentSections to {item 2 of ui's agentSections, item 1 of ui's agentSections}
	ui's endDrag()
	my check("a hidden agent keeps its place", ui's orderOverride, {"Agy", "Codex", "Claude"})
	set ui's absentAgents to {"Codex"}
	my check("absent agent's checkbox is disabled", (((ui's agentCheckbox("Codex"))'s subviews()'s objectAtIndex:0)'s isEnabled()) as boolean, false)

	set ui's orderOverride to {"Claude", "Codex", "Agy"}
	set ui's hiddenOverride to {}
	set {ui's usageRows, ui's allRows, ui's absentAgents, ui's styleOverride, ui's agentOverride, ui's menuOpen, ui's fetchInFlight, ui's lastFetchStart} to savedState
	ui's buildMenu()
end testAgentOrder

on testCostSwitch(ui)
	set savedRows to ui's usageRows
	set ui's usageRows to {{|agent|:"Claude", |group|:"Claude", |key|:"claude", |sub|:"", |label|:"7d", |remaining|:8, |reset|:3000, |reset_expired|:false, |age|:0, |state|:"crit", |pace|:50, |plan|:"Pro", |calculating|:false, |lower_bound|:false, |api_usd|:114.39, |subscription_usd|:2.82}}
	repeat with isOn in {true, false}
		set ui's costsOverride to contents of isOn
		ui's buildMenu()
		set switchItem to ui's settingsMenu's itemWithTitle:"Cost analysis"
		my check("cost switch keeps plan and quota", {(switchItem's |state|()) as integer is 1, my menuText(ui) contains "$114.39", my menuText(ui) contains "x40.5", my menuText(ui) contains "Pro", my menuText(ui) contains "8%"}, {contents of isOn, contents of isOn, contents of isOn, true, true})
	end repeat
	set ui's costsOverride to true
	script expiringUI
		property parent : ui
		property calls : 0
		on multipleReset(agentName)
			set calls to calls + 1
			if calls is 1 then return 1 -- expires while the menu is being built
			return 9999999999
		end multipleReset
	end script
	expiringUI's buildMenu()
	set quitCount to 0
	repeat with ttl in ((ui's theMenu's itemArray())'s valueForKey:"title") as list
		if (contents of ttl) is "Quit UsageBar" then set quitCount to quitCount + 1
	end repeat
	my check("an expiry during a build does not repeat the actions", {expiringUI's calls > 1, quitCount}, {true, 1})
	set ui's usageRows to savedRows
	ui's buildMenu()
end testCostSwitch

-- The queued fetch starts while another option is switched on. It must not queue one more.
on testQueuedFetch(ui)
	set savedState to {ui's fetchTask, ui's fetchInFlight, ui's fetchIssue, ui's lastFetchStart, ui's fetchLauncherOverride, ui's refetchWanted}
	script finishedFetch
		on isRunning()
			return false
		end isRunning
		on terminationStatus()
			return 0
		end terminationStatus
	end script
	script nextFetch
		property launches : 0
		on launchFetch()
			set launches to launches + 1
			return me
		end launchFetch
		on isRunning()
			return true
		end isRunning
	end script
	set ui's fetchTask to finishedFetch
	set ui's fetchLauncherOverride to nextFetch
	set ui's refetchWanted to true
	ui's fetchAgain()
	my check("a queued fetch covers a later switch", {nextFetch's launches, ui's refetchWanted}, {1, false})
	ui's fetchAgain()
	my check("a switch during a running fetch queues another", {nextFetch's launches, ui's refetchWanted}, {1, true})
	set {ui's fetchTask, ui's fetchInFlight, ui's fetchIssue, ui's lastFetchStart, ui's fetchLauncherOverride, ui's refetchWanted} to savedState
end testQueuedFetch

on testExtremeText(ui)
	repeat with example in {{"≥$1,234,567.89", "≥$1.23M"}, {"$9,999.99", "$9,999.99"}, {"$12,345.67", "$12.3K"}, {"$999,999.99", "$999K"}, {"x1,000,000,000.0", "x1.00B"}, {"$1,000,000,000,000.00", "$1.00T"}, {"x1,234,567,890,123,456.0", "x999T+"}, {"–", "–"}, {"", ""}}
		my check("compact figure", ui's compactFigure(item 1 of example), item 2 of example)
	end repeat
	set savedRows to ui's usageRows
	set sharedFields to {|label|:"7d", |remaining|:8, |reset|:3000, |reset_expired|:false, |age|:900000, |state|:"crit", |pace|:50, |calculating|:false, |lower_bound|:true, |error|:"", |error_detail|:""}
	repeat with planName in {"Pro", "An unusually long subscription plan name that keeps going"}
		set claudeRow to {|agent|:"Claude", |group|:"Claude", |key|:"claude", |sub|:"", |plan|:contents of planName, |api_usd|:9.9999999999999E+11, |subscription_usd|:9.876543210987E+11} & sharedFields
		set codexRow to {|agent|:"Codex", |group|:"Codex", |key|:"codex", |sub|:"", |plan|:"Pro 100", |api_usd|:9.9999999999999E+11, |subscription_usd|:0.01} & sharedFields
		set agyRow to {|agent|:"Agy", |group|:"agy Gemini", |key|:"agy", |sub|:"Gemini", |plan|:"AI Ultra 20x", |api_usd|:144.44, |subscription_usd|:3.28} & sharedFields
		set brokenRow to {|state|:"error", |label|:"5h", |remaining|:-1, |error|:"cli_error", |error_detail|:"line one" & linefeed & "line two that goes on far past the right edge of the menu"} & codexRow
		set ui's usageRows to {claudeRow, codexRow, brokenRow, agyRow}
		ui's buildMenu()
		my check("huge figures shorten and stay legible", {(my headerField(ui, 1, "≥$999B")'s |font|()'s pointSize() as real) ≥ 10, my rightEdge(my headerField(ui, 2, "≥x99.9T"))}, {true, 317})
		my check("full figures stay in the tooltip", (my headerField(ui, 1, "≥$999B")'s toolTip() as text) contains "≥$999,999,999,999.99 / $987,654,321,098.70", true)
		set problems to {}
		set labelCount to 0
		repeat with menuItem in (ui's theMenu's itemArray() as list)
			set itemView to menuItem's view()
			if itemView is not missing value then
				set {foundProblems, foundCount} to my textProblems(itemView)
				set problems to problems & foundProblems
				set labelCount to labelCount + foundCount
			end if
		end repeat
		my check("labels stay on one line, inside their view and apart", {problems, labelCount > 20}, {{}, true})
	end repeat
	-- Ordinary figures, including the widest percentage, must never be cut.
	repeat with languageCode in {"en", "ko"}
		set ui's languageOverride to contents of languageCode
		repeat with quota in {0, 8, 100}
			set ordinaryRow to {|remaining|:contents of quota, |plan|:"Max 20x", |api_usd|:1273.99, |subscription_usd|:23, |age|:0} & agyRow
			set ui's usageRows to {ordinaryRow, {|sub|:"Claude / GPT", |group|:"agy Claude/GPT", |label|:"5h"} & ordinaryRow}
			ui's buildMenu()
			set cutLabels to {}
			repeat with menuItem in (ui's theMenu's itemArray() as list)
				set itemView to menuItem's view()
				if itemView is not missing value then set cutLabels to cutLabels & my cutText(itemView)
			end repeat
			my check("ordinary labels are not cut", cutLabels, {})
		end repeat
	end repeat
	set ui's languageOverride to "en"
	set ui's usageRows to savedRows
	ui's buildMenu()
end testExtremeText

on cutText(parentView)
	set cutLabels to {}
	repeat with childView in (parentView's subviews() as list)
		if (childView's isKindOfClass:(current application's NSTextField)) as boolean then
			if ((childView's intrinsicContentSize())'s width as real) > (current application's NSWidth(childView's frame()) as real) then set end of cutLabels to childView's stringValue() as text
		else
			set cutLabels to cutLabels & my cutText(childView)
		end if
	end repeat
	return cutLabels
end cutText

-- The area the text covers, less 1 pt of line padding above and below.
on inkRect(fieldView)
	set fieldFrame to fieldView's frame()
	set fieldW to current application's NSWidth(fieldFrame) as real
	set inkW to (fieldView's intrinsicContentSize())'s width as real
	if inkW > fieldW then set inkW to fieldW
	set inkX to current application's NSMinX(fieldFrame) as real
	if (fieldView's alignment() as integer) is (current application's NSTextAlignmentRight as integer) then set inkX to inkX + fieldW - inkW
	return current application's NSMakeRect(inkX, (current application's NSMinY(fieldFrame) as real) + 1, inkW, (current application's NSHeight(fieldFrame) as real) - 2)
end inkRect

on textProblems(parentView)
	set problems to {}
	set labelCount to 0
	set seenFields to {}
	repeat with childView in (parentView's subviews() as list)
		if (childView's isKindOfClass:(current application's NSTextField)) as boolean then
			set txt to childView's stringValue() as text
			if txt is not "" and not (childView's isHidden() as boolean) then
				if txt contains linefeed or (childView's maximumNumberOfLines() as integer) is not 1 or (childView's lineBreakMode() as integer) is not (current application's NSLineBreakByTruncatingTail as integer) then set end of problems to "wraps: " & txt
				set fieldFrame to childView's frame()
				if (current application's NSMinX(fieldFrame) as real) < 0 or (current application's NSMaxX(fieldFrame) as real) > (current application's NSWidth(parentView's |bounds|()) as real) then set end of problems to "outside: " & txt
				repeat with otherField in seenFields
					if (current application's NSIntersectsRect(my inkRect(childView), my inkRect(otherField))) as boolean then set end of problems to "overlaps: " & txt & " | " & (otherField's stringValue() as text)
				end repeat
				set end of seenFields to contents of childView
				set labelCount to labelCount + 1
			end if
		else
			set {foundProblems, foundCount} to my textProblems(childView)
			set problems to problems & foundProblems
			set labelCount to labelCount + foundCount
		end if
	end repeat
	return {problems, labelCount}
end textProblems

on testHeaderColumns(ui)
	set savedRows to ui's usageRows
	set sharedFields to {|label|:"7d", |reset|:3000, |reset_expired|:false, |age|:0, |state|:"ok", |sub|:"", |pace|:-1, |calculating|:false, |lower_bound|:false}
	set claudeRow to {|agent|:"Claude", |group|:"Claude", |key|:"claude", |remaining|:8, |plan|:"Pro", |api_usd|:114.39, |subscription_usd|:2.82, |lower_bound|:true, |age|:800} & sharedFields
	set codexRow to {|agent|:"Codex", |group|:"Codex", |key|:"codex", |remaining|:51, |plan|:"Pro 100", |api_usd|:99999.99, |subscription_usd|:100} & sharedFields
	set agyRow to {|agent|:"Agy", |group|:"agy Gemini", |key|:"agy", |remaining|:98, |plan|:"AI Pro", |api_usd|:144.44, |subscription_usd|:3.23} & sharedFields
	set ui's usageRows to {claudeRow, codexRow, agyRow}
	ui's buildMenu()
	my checkColumns(ui, false, "Pro 100")
	set rowCount to 0
	repeat with pair in (ui's resetLabels)
		set resetField to item 1 of pair
		set rowView to resetField's superview()
		if (ui's rectH(rowView's frame())) = 38 then
			repeat with childView in (rowView's subviews() as list)
				if (childView's isKindOfClass:(current application's NSTextField)) as boolean then
					if (childView's stringValue() as text) ends with "%" then
						set rowCount to rowCount + 1
						my check("quota row percentage and reset edges", {my rightEdge(childView), my rightEdge(resetField)}, {67, 317})
						my check("quota row text right aligned", {childView's alignment() as integer, resetField's alignment() as integer}, {2, 2})
					end if
				end if
			end repeat
		end if
	end repeat
	my check("all quota rows measured", rowCount, 3)
	set longPlan to "A very long subscription plan name"
	set ui's usageRows to {claudeRow, {|plan|:longPlan} & codexRow, agyRow}
	ui's buildMenu()
	my checkColumns(ui, true, longPlan)
	set ui's usageRows to {{|calculating|:true} & claudeRow, codexRow, {|subscription_usd|:-1} & agyRow}
	ui's buildMenu()
	set subEdge to my rightEdge(my headerField(ui, 2, "$100.00"))
	my check("pending and unknown align with subscription", {my rightEdge(my headerField(ui, 1, "Calculating…")), my rightEdge(my headerField(ui, 3, "–"))}, {subEdge, subEdge})
	my check("unknown keeps API and slash alignment", {my rightEdge(my headerField(ui, 3, "$144.44")), my rightEdge(my headerField(ui, 3, "/"))}, {my rightEdge(my headerField(ui, 2, "$99,999.99")), my rightEdge(my headerField(ui, 2, "/"))})
	set ui's usageRows to {{|remaining|:100} & claudeRow, agyRow}
	ui's buildMenu()
	my check("no multiple uses full width", {my rightEdge(my headerField(ui, 1, "$2.82")), my rightEdge(my headerField(ui, 2, "$3.23"))}, {317, 317})
	set ui's usageRows to savedRows
	ui's buildMenu()
end testHeaderColumns

on runCacheTests(ui, tempDir, fm)
	set cacheFile to tempDir & "/usage.json"
	set workerPath to tempDir & "/worker"
	set gateFile to tempDir & "/gate"
	set workerSource to current application's NSString's stringWithString:("#!/bin/sh" & linefeed & "while [ ! -f \"$1\" ]; do /bin/sleep 0.02; done" & linefeed & "exit \"$2\"" & linefeed)
	if not ((workerSource's writeToFile:workerPath atomically:true encoding:(current application's NSUTF8StringEncoding) |error|:(missing value)) as boolean) then error "Could not write test worker"
	set executableAttrs to current application's NSDictionary's dictionaryWithObject:493 forKey:(current application's NSFilePosixPermissions)
	if not ((fm's setAttributes:executableAttrs ofItemAtPath:workerPath |error|:(missing value)) as boolean) then error "Could not make test worker executable"
	script worker
		property launches : 0
		property executablePath : missing value
		property taskArguments : {}
		property targetUI : missing value
		on launchFetch()
			set launches to launches + 1
			return targetUI's launchFetchTask(executablePath, taskArguments)
		end launchFetch
	end script
	set worker's executablePath to workerPath
	set worker's taskArguments to {gateFile, "0"}
	set worker's targetUI to ui
	set ui's fetchLauncherOverride to worker
	set ui's cachePathOverride to cacheFile
	set ui's forceDark to false
	set ui's languageOverride to "en"
	set ui's styleOverride to "lowest"
	set ui's paceDeltaOverride to true
	set ui's costsOverride to true
	set ui's autoStartOverride to false -- never the user's choice
	set ui's nowOverride to 1010
	set ui's uptimeOverride to 1010
	set ui's theMenu to current application's NSMenu's alloc()'s init()

	-- Real startup probe (no override): must not error and must not suppress in this logged-in session.
	set realSession to ui's consoleSessionDict()
	my check("real console session is readable", realSession is not missing value, true)
	my check("real console session is active and unlocked", ui's sessionFlags(realSession), {false, false})
	my check("unreadable session state fails open", ui's sessionFlags(current application's NSData's |data|()), {false, false})
	my check("missing session state fails open", ui's sessionFlags(missing value), {false, false})

	set inactiveSession to current application's NSDictionary's dictionaryWithDictionary:{|kCGSSessionOnConsoleKey|:false, |CGSSessionScreenIsLocked|:true}
	set ui's startupStateOverride to {inactiveSession, true}
	ui's startMonitoring()
	my check("startup suppresses its first fetch in an inactive, sleeping, locked session", {ui's sessionInactive, ui's displayAsleep, ui's screenLocked, worker's launches}, {true, true, true, 0})
	ui's displayWoke:(missing value)
	ui's lockedOff:(missing value)
	my check("wake and unlock keep the inactive session suppressed", ui's isSuppressed(), true)
	ui's sessionActivated:(missing value)
	my check("activation restores scheduling", ui's isSuppressed(), false)
	set ui's lastFetchStart to 1000

	set quotaFields to "{\"group\":\"Claude\",\"agent\":\"Claude\",\"key\":\"claude\",\"sub\":\"\",\"label\":\"7d\",\"used\":25,\"remaining\":75,\"state\":\"ok\",\"reset\":1130,\"age\":0,\"error\":\"\",\"error_detail\":\"\",\"absent\":false"
	set legacyRow to quotaFields & "}"
	set quotaRow to quotaFields & ",\"pace\":40,\"reset_expired\":false}"
	set absentFields to "\",\"sub\":\"\",\"label\":\"\",\"used\":-1,\"remaining\":-1,\"state\":\"error\",\"reset\":0,\"age\":-1,\"error\":\"not_installed\",\"error_detail\":\"\",\"absent\":true}"
	set absentClaude to "{\"group\":\"Claude\",\"agent\":\"Claude\",\"key\":\"claude" & absentFields
	set absentCodex to "{\"group\":\"Codex\",\"agent\":\"Codex\",\"key\":\"codex" & absentFields
	set absentAgy to "{\"group\":\"agy\",\"agent\":\"Agy\",\"key\":\"agy" & absentFields
	my writeCache(cacheFile, "{\"updated\":1000,\"rows\":[" & quotaRow & "," & absentCodex & "]}", 2000)
	ui's menuWillOpen:(missing value)
	my check("invalid iconColor defaults to colour", ui's iconColored(), true)
	my check("initial cache renders quota and countdown", (my menuText(ui) contains "75%") and (my menuText(ui) contains "↻ 2m"), true)
	set goodRows to ui's usageRows
	set goodAbsent to ui's absentAgents
	set badStamp to 2001
	set malformedCaches to {¬
		{"array root", "[]"}, {"missing rows", "{}"}, {"null rows", "{\"updated\":1005,\"rows\":null}"}, ¬
		{"scalar row", "{\"updated\":1005,\"rows\":[5]}"}, {"boolean timestamp", "{\"updated\":true,\"rows\":[" & absentAgy & "]}"}, ¬
		{"text in number field", "{\"updated\":1005,\"rows\":[" & quotaFields & ",\"pace\":\"40\"}]}"}, ¬
		{"boolean in number field", "{\"updated\":1005,\"rows\":[" & quotaFields & ",\"pace\":true}]}"}, ¬
		{"number in boolean field", "{\"updated\":1005,\"rows\":[" & absentAgy & "," & quotaFields & ",\"reset_expired\":1}]}"}, ¬
		{"number in text field", "{\"updated\":1005,\"rows\":[{\"group\":\"Claude\",\"agent\":1,\"key\":\"claude\",\"sub\":\"\",\"label\":\"7d\",\"used\":25,\"remaining\":75,\"state\":\"ok\",\"reset\":1130}]}"}, ¬
		{"truncated JSON", "{\"updated\":1005,\"rows\":["}}
	repeat with example in malformedCaches
		set {caseName, badJSON} to contents of example
		my writeCache(cacheFile, badJSON, badStamp)
		ui's pollWhileOpen:(missing value)
		my check(caseName & " preserves last-good cache", {ui's usageRows, ui's absentAgents, ui's updatedEpoch}, {goodRows, goodAbsent, 1000})
		set labels to my menuText(ui)
		my check(caseName & " leaves a usable menu with a read error", (labels contains "75%") and (labels contains "Couldn’t read usage cache") and (labels contains "Refresh"), true)
		set badStamp to badStamp + 1
	end repeat
	fm's removeItemAtPath:cacheFile |error|:(missing value)
	ui's pollWhileOpen:(missing value)
	my check("missing cache preserves quota and shows read error", (my menuText(ui) contains "75%") and (my menuText(ui) contains "Couldn’t read usage cache"), true)

	my writeCache(cacheFile, "{\"updated\":1010,\"rows\":[" & legacyRow & "]}", badStamp - 1)
	ui's pollWhileOpen:(missing value)
	my check("next good file recovers at the rejected stamp", {ui's updatedEpoch, ui's absentAgents, ui's cacheReadFailed}, {1010, {}, false})
	my check("legacy row without pace renders the full menu", {|pace| of item 1 of (ui's usageRows), my menuText(ui) contains "75%"}, {-1, true})
	my check("legacy cache hides costs", my menuText(ui) contains "$", false)
	set unsafeRow to quotaFields & ",\"plan\":\"private@example.invalid\",\"calculating\":false,\"api_usd\":1,\"subscription_usd\":1,\"lower_bound\":false}"
	my writeCache(cacheFile, "{\"updated\":1010,\"rows\":[" & unsafeRow & "]}", badStamp)
	ui's pollWhileOpen:(missing value)
	my check("unsafe cached plan omitted while quota survives", {my menuText(ui) contains "private@", my menuText(ui) contains "75%", |plan| of item 1 of (ui's usageRows)}, {false, true, ""})
	my testMultiples(ui)
	set costRow to "{\"group\":\"Claude\",\"agent\":\"Claude\",\"key\":\"claude\",\"sub\":\"\",\"label\":\"5h\",\"used\":0,\"remaining\":100,\"state\":\"ok\",\"reset\":2000,\"age\":0,\"plan\":\"An unusually long subscription plan name\",\"calculating\":false,\"api_usd\":12345.67,\"subscription_usd\":98765.4,\"lower_bound\":true}"
	set weeklyRow to "{\"group\":\"Claude\",\"agent\":\"Claude\",\"key\":\"claude\",\"sub\":\"\",\"label\":\"7d\",\"used\":2.1,\"remaining\":97.9,\"state\":\"ok\",\"reset\":1800,\"age\":0}"
	my writeCache(cacheFile, "{\"updated\":1010,\"rows\":[" & costRow & "," & weeklyRow & "]}", badStamp)
	ui's pollWhileOpen:(missing value)
	set ui's nowOverride to 1670
	ui's updateMenuTiming()
	set ageField to item 1 of item 1 of (ui's ageLabels)
	set amountField to my headerField(ui, 1, "≥$12,345.67")
	set ratioField to my headerField(ui, 1, "≥x0.1")
	set planField to my headerField(ui, 1, "An unusually long subscription plan name")
	repeat with boxView in (ageField's superview()'s subviews() as list)
		if (boxView's isKindOfClass:(current application's NSBox)) as boolean then
			if (boxView's borderWidth() as real) > 0 then set badgeBox to contents of boxView
		end if
	end repeat
	my check("header grouped dollars", my menuText(ui) contains "$98,765.40", true)
	my check("header stale while open", ageField's stringValue() as text, "◷ 11m ago")
	my check("boxed plan and stale label avoid amount", {(current application's NSIntersectsRect(badgeBox's frame(), amountField's frame())) as boolean, (current application's NSIntersectsRect(ageField's frame(), amountField's frame())) as boolean}, {false, false})
	my check("ratio aligned to the panel inset", my rightEdge(ratioField), 317)
	my check("amount and age clear ratio", {(current application's NSIntersectsRect(amountField's frame(), ratioField's frame())) as boolean, (current application's NSIntersectsRect(ageField's frame(), ratioField's frame())) as boolean}, {false, false})
	my check("five-digit dollars fit", (ui's rectW(amountField's frame())) ≥ (amountField's intrinsicContentSize()'s width as real), true)
	my check("only ratio receives neutral tint", {(amountField's textColor()'s isEqual:(current application's NSColor's labelColor())) as boolean, (ratioField's textColor()'s isEqual:(current application's NSColor's secondaryLabelColor())) as boolean}, {true, true})
	my check("long plan tooltip", planField's toolTip() as text, "An unusually long subscription plan name")
	my check("cost explanation", (amountField's toolTip() as text) contains "Weekly" and (ratioField's toolTip() as text) contains "divided by", true)
	set ui's nowOverride to 1800
	ui's updateMenuTiming()
	my check("weekly reset hides ratio while open but keeps both amounts", {my menuText(ui) contains "≥x", my menuText(ui) contains "≥$12,345.67", my menuText(ui) contains "$98,765.40"}, {false, true, true})
	my check("unknown subscription", ui's costParts({|calculating|:false, |lower_bound|:false, |api_usd|:0, |subscription_usd|:-1}), {"$0.00", "/", "–"})
	set ui's languageOverride to "ko"
	my check("calculating in Korean", ui's costParts({|calculating|:true}), {"", "", "계산 중…"})
	set ui's languageOverride to "en"
	set ui's nowOverride to 1010
	my testHeaderColumns(ui)
	my testExtremeText(ui)
	my testCostSwitch(ui)

	-- These JSON documents have equal lengths and all writes reuse the same mtime.
	my writeCache(cacheFile, "{\"updated\":1011,\"rows\":[" & legacyRow & "]}", badStamp - 1)
	ui's pollWhileOpen:(missing value)
	my check("same-mtime atomic replacement reloads", ui's updatedEpoch, 1011)
	my writeCacheFile(cacheFile, "{\"updated\":1010,\"rows\":[" & legacyRow & "]}", badStamp - 1, false)
	ui's pollWhileOpen:(missing value)
	my check("same-mtime same-size in-place rewrite reloads", ui's updatedEpoch, 1010)

	set paddedJSON to current application's NSString's stringWithString:("{\"updated\":1010,\"rows\":[" & legacyRow & "]}")
	set cacheLimit to ui's CACHE_BYTE_LIMIT
	set atLimit to (paddedJSON's stringByPaddingToLength:cacheLimit withString:" " startingAtIndex:0) as text
	my writeCache(cacheFile, atLimit, badStamp)
	ui's pollWhileOpen:(missing value)
	my check("valid cache at the read limit is accepted", ui's cacheReadFailed, false)
	my writeCache(cacheFile, atLimit & " ", badStamp)
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("oversized valid JSON preserves already displayed quota and reports a read error", (labels contains "75%") and (labels contains "Couldn’t read usage cache"), true)
	my writeCache(cacheFile, atLimit, badStamp)
	ui's pollWhileOpen:(missing value)
	my check("restoring the previously accepted bytes clears the read error", ui's cacheReadFailed, false)

	set siblingRow to "{\"group\":\"Codex\",\"agent\":\"Codex\",\"key\":\"codex\",\"sub\":\"\",\"label\":\"5h\",\"used\":16,\"remaining\":84,\"state\":\"ok\",\"reset\":1310,\"age\":0}"
	repeat with timingFields in {",\"reset\":1797817000000,\"age\":1e12,\"pace\":40,\"reset_expired\":true}", ",\"reset\":\"invalid\",\"age\":null}", "}"}
		set timingRow to "{\"group\":\"Claude\",\"agent\":\"Claude\",\"key\":\"claude\",\"sub\":\"\",\"label\":\"7d\",\"used\":35,\"remaining\":65,\"state\":\"ok\"" & contents of timingFields
		my writeCache(cacheFile, "{\"updated\":1010,\"rows\":[" & timingRow & "," & siblingRow & "]}", badStamp)
		ui's pollWhileOpen:(missing value)
		set labels to my menuText(ui)
		my check("invalid age and reset keep the new percentage and render explicitly unknown", {labels contains "65%", labels contains "Snapshot age unknown", labels contains "Reset time unknown", labels contains "awaiting update", ui's cacheReadFailed}, {true, true, true, false, false})
		my check("invalid timing keeps the other provider’s quota and countdown", {labels contains "84%", labels contains "↻ 5m"}, {true, true})
	end repeat

	set agyErrorRow to "{\"group\":\"agy Gemini\",\"agent\":\"Agy\",\"key\":\"agy\",\"sub\":\"Gemini\",\"label\":\"7d\",\"used\":-1,\"remaining\":-1,\"state\":\"error\",\"error\":\"read_failed\",\"error_detail\":\"invalid_usage\"}"
	set claudeErrorRow to "{\"group\":\"Claude\",\"agent\":\"Claude\",\"key\":\"claude\",\"sub\":\"\",\"label\":\"\",\"used\":-1,\"remaining\":-1,\"state\":\"error\",\"error\":\"unreadable_snapshot\"}"
	my writeCache(cacheFile, "{\"updated\":1010,\"rows\":[" & claudeErrorRow & "," & agyErrorRow & "]}", badStamp)
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("English menu identifies the weekly error and preserves the provider error", {labels contains "▲ Weekly · Couldn’t read usage", labels contains "▲ Couldn’t read snapshot"}, {true, true})
	set ui's languageOverride to "ko"
	ui's buildMenu()
	set labels to my menuText(ui)
	my check("Korean menu identifies the weekly error and preserves the provider error", {labels contains "▲ 주간 · 사용량을 읽을 수 없음", labels contains "▲ 스냅샷을 읽을 수 없음"}, {true, true})
	set ui's languageOverride to "en"

	my writeCache(cacheFile, "{\"updated\":1011,\"rows\":[" & legacyRow & "]}", badStamp)
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("future cache clock shows age as unknown and keeps quota", {labels contains "75%", labels contains "Snapshot age unknown", labels contains "Cache age unknown"}, {true, true, true})
	my writeCache(cacheFile, "{\"updated\":1010,\"rows\":[" & legacyRow & "]}", badStamp)
	ui's pollWhileOpen:(missing value)

	ui's displaySlept:(missing value)
	my testAgentOrder(ui)
	my testQueuedFetch(ui)
	set writeFailed to false
	try
		ui's writePNG(ui's mkView(10), "/nonexistent/x.png")
	on error
		set writeFailed to true
	end try
	my check("a preview that cannot be written fails", writeFailed, true)

	-- Only Refresh, Settings and Quit follow the footer. Settings holds every option.
	set mainTitles to items -3 thru -1 of (((ui's theMenu's itemArray())'s valueForKey:"title") as list)
	my check("main menu actions", mainTitles, {"Refresh", "Settings", "Quit UsageBar"})
	set optionTitles to ((ui's settingsMenu's itemArray())'s valueForKey:"title") as list
	my check("settings options", optionTitles, {"Display", "Cost analysis", "Start Claude 5h window after reset", "Language", ""})
	my check("settings hold the slider", ((ui's settingsMenu's itemAtIndex:4)'s view()) is not missing value, true)

	-- Auto-start runs a fetch once the Claude 5h window has ended, then waits before retrying.
	set fiveRows to {{|agent|:"Claude", |label|:"5h", |error|:"", |reset|:1000}}
	my check("auto-start fetch timing", {ui's autoStartFetchDue(fiveRows, 1004, 5000, missing value), ui's autoStartFetchDue(fiveRows, 1005, 5000, missing value), ui's autoStartFetchDue(fiveRows, 1005, 5000, 4500), ui's autoStartFetchDue(fiveRows, 1005, 5000, 4100), ui's autoStartFetchDue({}, 1005, 5000, missing value)}, {false, true, false, true, false})

	-- A window that Agy switched off shows 0% and its error. Other errors show no percentage.
	set savedRows to ui's usageRows
	set offRow to {|group|:"agy Claude/GPT", |agent|:"Agy", |key|:"agy2", |sub|:"Claude / GPT", |label|:"5h", |used|:-1, |remaining|:-1, |state|:"error", |pace|:-1, |reset|:0, |reset_expired|:false, |age|:-1, |error|:"read_failed", |error_detail|:"quota_disabled", |absent|:false}
	set shownTexts to {}
	repeat with detailRef in {"quota_disabled", "invalid_usage"}
		copy offRow to testRow
		set |error_detail| of testRow to contents of detailRef
		set ui's usageRows to {testRow}
		ui's buildMenu()
		set labels to my menuText(ui)
		set shownTexts to shownTexts & {labels contains "0%", labels contains "▲"}
	end repeat
	set ui's usageRows to savedRows
	ui's buildMenu()
	my check("switched-off window looks used up and keeps its error", shownTexts, {true, true, false, true})

	-- The app starts afresh after seven days, but not under an open menu or a running fetch.
	set savedState to {ui's launchedEpoch, ui's menuOpen, ui's fetchTask}
	set {ui's launchedEpoch, ui's menuOpen, ui's fetchTask} to {1000, false, missing value}
	set dueTimes to {ui's restartDue(1000 + 604799), ui's restartDue(1000 + 604800)}
	set ui's menuOpen to true
	set end of dueTimes to ui's restartDue(1000 + 604800)
	set {ui's menuOpen, ui's fetchTask} to {false, current application's NSObject's alloc()'s init()}
	set end of dueTimes to ui's restartDue(1000 + 604800)
	set {ui's launchedEpoch, ui's menuOpen, ui's fetchTask} to savedState
	my check("weekly restart waits for the menu and the collector", dueTimes, {false, true, false, false})

	-- Opening keeps a menu that is still right, and builds it again after a change.
	set builtSettings to ui's settingsMenu
	ui's menuDidClose:(missing value)
	ui's menuWillOpen:(missing value)
	set keptMenu to (builtSettings's isEqual:(ui's settingsMenu)) as boolean
	ui's menuDidClose:(missing value)
	set savedCosts to ui's costsOverride
	set ui's costsOverride to not (ui's costsEnabled())
	ui's menuWillOpen:(missing value)
	my check("an unchanged menu is kept and a changed option rebuilds it", {keptMenu, (builtSettings's isEqual:(ui's settingsMenu)) as boolean}, {true, false})
	ui's menuDidClose:(missing value)
	set ui's costsOverride to savedCosts
	set ui's lastCacheData to missing value
	ui's serviceRefresh()
	set builtSettings to ui's settingsMenu
	my check("new data prepares the closed menu", ui's builtState is ui's menuState(), true)
	ui's menuWillOpen:(missing value)
	my check("the prepared menu opens as it is", (builtSettings's isEqual:(ui's settingsMenu)) as boolean, true)

	-- A rebuild waits while Settings is open, since it would close the submenu.
	set openSettings to ui's settingsMenu
	ui's menuWillOpen:openSettings
	my check("opening Settings keeps the main menu open", {ui's menuOpen, ui's settingsOpen}, {true, true})
	ui's rebuildMenu()
	my check("rebuild waits for Settings", {(openSettings's isEqual:(ui's settingsMenu)) as boolean, ui's rebuildWanted}, {true, true})
	ui's menuDidClose:openSettings
	my check("closing Settings keeps the main menu open", {ui's menuOpen, ui's settingsOpen}, {true, false})
	set ui's nowOverride to 1070
	ui's pollWhileOpen:(missing value)
	my check("waiting rebuild runs after Settings closes", {(openSettings's isEqual:(ui's settingsMenu)) as boolean, ui's rebuildWanted}, {false, false})
	my check("open menu countdown follows the clock", my menuText(ui) contains "↻ 1m", true)
	set ui's nowOverride to 1130
	ui's pollWhileOpen:(missing value)
	my check("open menu shows a reset that just expired", my menuText(ui) contains "Reset · awaiting update", true)
	set ui's nowOverride to 1670
	set ui's uptimeOverride to 1670
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("open menu ages a zero-age snapshot and warns of stale cache", (labels contains "◷ 11m ago") and (labels contains "Usage cache is stale"), true)
	my check("open polling suppresses background refresh during sleep", worker's launches, 0)
	ui's displayWoke:(missing value)
	set ui's lastFetchStart to 1371
	set ui's nowOverride to 100
	ui's pollWhileOpen:(missing value)
	my check("open polling waits for the uptime interval after a wall-clock rollback", worker's launches, 0)
	set ui's uptimeOverride to 1671
	ui's pollWhileOpen:(missing value)
	my check("open polling launches a due refresh despite wall-clock rollback", {worker's launches, ui's lastFetchStart, ui's fetchInFlight, my menuText(ui) contains "Fetching…"}, {1, 1671, true, true})
	set ui's REFRESH_INTERVAL to 1
	set ui's nowOverride to 100000
	set ui's uptimeOverride to 1672
	my writeCache(cacheFile, "{\"updated\":1000,\"rows\":[" & legacyRow & "]}", badStamp)
	ui's pollWhileOpen:(missing value)
	ui's refreshNow:(missing value)
	ui's refreshNow:(missing value)
	my check("old cache, background polling and repeated manual refresh preserve the active request", {ui's updatedEpoch, worker's launches, ui's lastFetchStart, my menuText(ui) contains "Fetching…"}, {1000, 1, 1671, true})
	set ui's REFRESH_INTERVAL to 300

	set ui's nowOverride to 50
	set ui's uptimeOverride to 1731
	ui's pollWhileOpen:(missing value)
	ui's menuDidClose:(missing value)
	ui's menuWillOpen:(missing value)
	ui's refreshNow:(missing value)
	set labels to my menuText(ui)
	my check("uptime expiry updates the footer and keeps coalescing all triggers until exit", {labels contains "Fetching…", labels contains "Usage refresh is taking longer than expected", worker's launches, ui's lastFetchStart}, {false, true, 1, 1671})

	set ui's nowOverride to 1672
	my writeCache(cacheFile, "{\"updated\":1672,\"rows\":[" & absentClaude & "," & absentCodex & "," & absentAgy & "]}", badStamp)
	my writeCache(gateFile, "", badStamp)
	(ui's fetchTask)'s waitUntilExit()
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("tracked success clears the slow state and the all-absent cache renders", {labels contains "No supported CLI or app installed", labels contains "Loading usage…", labels contains "Fetching…", labels contains "taking longer", ui's fetchTask}, {true, false, false, false, missing value})
	my check("all absent hides all agents", ui's presentAgents(), {})

	set worker's taskArguments to {gateFile, "42"}
	ui's refreshNow:(missing value)
	(ui's fetchTask)'s waitUntilExit()
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("a real failing worker exit clears fetching and reports failure", {labels contains "Usage refresh failed", labels contains "Fetching…", ui's fetchTask}, {true, false, missing value})
	set worker's executablePath to tempDir & "/missing-worker"
	ui's refreshNow:(missing value)
	set labels to my menuText(ui)
	my check("a missing executable reports launch failure without leaving an active request", {labels contains "Couldn’t start usage refresh", labels contains "Fetching…", ui's fetchTask}, {true, false, missing value})
	set worker's executablePath to workerPath
	set worker's taskArguments to {gateFile, "0"}
	ui's refreshNow:(missing value)
	(ui's fetchTask)'s waitUntilExit()
	ui's pollWhileOpen:(missing value)
	set labels to my menuText(ui)
	my check("successful retry clears the indicator even without a new cache", {labels contains "Couldn’t start usage refresh", labels contains "Fetching…", ui's fetchTask}, {false, false, missing value})

	set ui's languageOverride to "ko"
	ui's buildMenu()
	my check("all absent completes the Korean menu", my menuText(ui) contains "설치된 지원 CLI나 앱이 없습니다", true)
end runCacheTests

on run
	set root to do shell script "cd " & quoted form of (POSIX path of ((path to me as text) & "::")) & "/.. && pwd"
	set ui to load script ((root & "/build/UsageBar.app/Contents/Resources/Scripts/main.scpt") as POSIX file)

	my check("background due at 300s", ui's fetchDue(1300, 1000, 300, false), true)
	my check("background not due at 299s", ui's fetchDue(1299, 1000, 300, false), false)
	my check("suppressed never due", ui's fetchDue(99999, 0, 300, true), false)
	my check("first fetch is due even just after system startup", ui's fetchDue(10, missing value, 300, false), true)
	my check("open within cooldown", ui's fetchDue(1059, 1000, ui's OPEN_COOLDOWN, false), false)
	my check("open after cooldown", ui's fetchDue(1060, 1000, ui's OPEN_COOLDOWN, false), true)
	my check("intervals", {ui's REFRESH_INTERVAL, ui's OPEN_COOLDOWN}, {300, 60})

	-- refresh interval slider: ten notches from half to double
	set oldLanguage to ui's languageOverride
	set ui's languageOverride to "ko"
	repeat with expected in {{0, 0.5, 600, "열 때 30초 · 평소 150초"}, {4, 0.9, 600, "열 때 54초 · 평소 270초"}, {5, 1, 600, "열 때 60초 · 평소 300초"}, {6, 1.25, 750, "열 때 75초 · 평소 375초"}, {9, 2, 1200, "열 때 120초 · 평소 600초"}, {10, 1, 600, "열 때 60초 · 평소 300초"}, {-1, 1, 600, "열 때 60초 · 평소 300초"}, {"x", 1, 600, "열 때 60초 · 평소 300초"}}
		set {stepValue, scaleValue, staleSecs, valueText} to contents of expected
		set ui's stepOverride to stepValue
		my check("refresh step " & stepValue, {ui's refreshScale() as real, round (ui's staleLimit()), ui's rateText()}, {scaleValue as real, staleSecs, valueText})
	end repeat
	set ui's stepOverride to 5
	set rateView to ui's refreshRateView()
	set rateSlider to last item of ((rateView's subviews()) as list)
	my check("slider notches", {(rateSlider's numberOfTickMarks()) as integer, (rateSlider's allowsTickMarkValuesOnly()) as boolean, (rateSlider's integerValue()) as integer}, {10, true, 5})
	repeat with expected in {{0, "열 때 30초 · 평소 150초"}, {9, "열 때 120초 · 평소 600초"}, {5, "열 때 60초 · 평소 300초"}}
		set {notch, valueText} to contents of expected
		rateSlider's setDoubleValue:notch
		ui's chooseRefreshRate:rateSlider
		my check("slider notch " & notch, {ui's stepOverride, ((rateView's viewWithTag:1)'s stringValue()) as text}, {notch, valueText})
	end repeat
	set ui's languageOverride to oldLanguage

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
	set split to ui's splitRows({{|agent|:"Claude", |key|:"claude", |label|:"7d", |remaining|:50, |absent|:false}, {|agent|:"Agy", |remaining|:-1, |absent|:true}, {|agent|:"Codex", |key|:"codex", |label|:"7d", |remaining|:70}})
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
		{|agent|:"Agy", |sub|:"Claude / GPT", |label|:"7d", |remaining|:8, |pace|:44, |state|:"warn", |key|:"agy2"}, ¬
		{|agent|:"Agy", |sub|:"Gemini", |label|:"5h", |remaining|:10, |pace|:100, |state|:"warn", |key|:"agy"}}
	set ui's usageRows to wideRows
	my check("window minutes", {ui's windowMinutes("5h"), ui's windowMinutes("7d"), ui's windowMinutes("x")}, {300, 10080, 0})
	my check("widest Claude is weekly", ui's widestIndex("Claude"), 2)
	my check("Agy summary uses Gemini, not a lower Claude / GPT", ui's widestIndex("Agy"), 3)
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
	my check("selected absolute title", ((ui's percentTitle("agent", false))'s |string|()) as text, "▲ 90%")
	my check("tooltip uses absolute remaining with setting off", ui's titleTooltip("agent"), "Claude 30% left · Codex – · Agy 90% left")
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
	my check("the summary names the agent the icon shows", {ui's heroIndex(), item 1 of ui's percentSelection("lowest", true)}, {{3, "Tightest limit"}, 3})
	set ui's paceDeltaOverride to false
	my check("without pace the summary is the lowest limit", {ui's heroIndex(), item 1 of ui's percentSelection("lowest", false)}, {{2, "Tightest limit"}, 2})
	set ui's paceDeltaOverride to true
	set ui's styleOverride to "agent"
	my check("Agy delta picks Gemini weekly", ui's percentSelection("agent", true), {3, -8})
	my check("agent hero stays absolute", ui's heroIndex(), {3, "Top agent"})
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
	set ui's usageRows to (ui's usageRows) & {item 3 of wideRows, item 4 of wideRows}
	my check("known pace beats lower absolute with unknown pace", ui's percentSelection("lowest", true), {3, -8})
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
	set ui's nowOverride to ui's updatedEpoch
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
	my check("English tooltip", ui's barsTooltip(), "Claude 30% left · Codex – · Agy 90% left")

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
	my check("Korean tooltip", ui's barsTooltip(), "Claude 30% 남음 · Codex – · Agy 90% 남음")
	my check("Korean pace option", (((((ui's iconMenuItem())'s submenu())'s itemAtIndex:6)'s title()) as text), "페이스 대비 표시")
	my check("Korean pace tooltip", ui's titleTooltip("lowest"), "Agy 페이스보다 8%p 초과 사용")
	my check("Korean ahead and on pace", {ui's deltaDescription(12), ui's deltaDescription(0)}, {"페이스보다 12%p 여유", "페이스와 동일"})
	my check("fresh ages are hidden and unknown ages are explicit", {ui's ageText({|age|:600}), ui's ageText({|age|:-1}), ui's ageText({})}, {"", "스냅샷 경과 시간 알 수 없음", "스냅샷 경과 시간 알 수 없음"})
	my check("old cache reset", ui's resetText({|reset|:(ui's updatedEpoch - 1)}), "리셋됨 · 갱신 대기")
	my check("past reset with stale false flag", ui's resetText({|reset|:(ui's updatedEpoch - 3700), |reset_expired|:false}), "리셋됨 · 갱신 대기")
	my check("negative duration clamps", ui's durationText(-3700), "0분")
	my check("old cache error", ui's errorText({}), "데이터를 읽을 수 없음")
	current application's NSTimeZone's setDefaultTimeZone:oldZone

	set cacheUI to load script ((root & "/build/UsageBar.app/Contents/Resources/Scripts/main.scpt") as POSIX file)
	my cacheTests(cacheUI)

	if failures is {} then return "OK " & passes & " checks"
	set AppleScript's text item delimiters to linefeed
	error "FAILED " & (count of failures) & linefeed & (failures as text)
end run
