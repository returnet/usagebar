-- Render the dropdown in both languages (light + dark) to PNG without opening the menu:
-- osascript tools/preview.applescript [OUT_DIR [USAGE_JSON]]   (default build/preview and the app's own cache)
use framework "AppKit"
use scripting additions

on run argv
	set root to do shell script "cd " & quoted form of (POSIX path of ((path to me as text) & "::")) & "/.. && pwd"
	if (count of argv) > 0 then
		set outDir to item 1 of argv
	else
		set outDir to root & "/build/preview"
	end if
	do shell script "mkdir -p " & quoted form of outDir
	set ui to load script ((root & "/build/UsageBar.app/Contents/Resources/Scripts/main.scpt") as POSIX file)
	if (count of argv) > 1 then set ui's cachePathOverride to item 2 of argv
	repeat with langCode in {"en", "ko"}
		set ui's languageOverride to contents of langCode
		ui's renderPreview(outDir & "/menu-light-" & langCode & ".png", false)
		ui's renderPreview(outDir & "/menu-dark-" & langCode & ".png", true)
	end repeat
	-- Synthetic icon rows ensure the sheet shows both signs even without a usage cache.
	set ui's absentAgents to {}
	set ui's agentOverride to "Claude"
	set ui's usageRows to {{|agent|:"Claude", |label|:"7d", |remaining|:62, |pace|:50, |state|:"ok", |key|:"claude"}, ¬
		{|agent|:"Codex", |label|:"7d", |remaining|:43, |pace|:51, |state|:"warn", |key|:"codex"}, ¬
		{|agent|:"Agy", |label|:"7d", |remaining|:82, |pace|:79, |state|:"ok", |key|:"agy"}}
	ui's renderIcons(outDir & "/icons.png")
	return outDir
end run
