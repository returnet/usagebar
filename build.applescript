-- Build build/UsageBar.app and install it to ~/Applications/UsageBar.app:  osascript build.applescript
-- Stay-open AppleScriptObjC applet with the fetcher compiled into Resources, no Dock icon.
-- The installed copy is the one to run: outside ~/Documents it reads nothing in a protected
-- folder, so macOS has no file-access permission to ask for.
property bundleID : "local.usagebar.UsageBar"
property oldBundleID : "local.applescriptutils.UsageBar" -- before the project rename

on run
	-- one-time: carry icon/language prefs over from the old bundle id
	do shell script "if ! defaults read " & bundleID & " >/dev/null 2>&1 && defaults read " & oldBundleID & " >/dev/null 2>&1; then defaults export " & oldBundleID & " - | defaults import " & bundleID & " -; fi"
	set root to do shell script "cd " & quoted form of (POSIX path of ((path to me as text) & "::")) & " && pwd"
	set appPath to root & "/build/UsageBar.app"
	set q to quoted form of appPath
	set plist to quoted form of (appPath & "/Contents/Info.plist")
	do shell script "rm -rf " & q & " && mkdir -p " & quoted form of (root & "/build")
	do shell script "osacompile -s -o " & q & " " & quoted form of (root & "/src/UsageBar.applescript")
	do shell script "osacompile -o " & quoted form of (appPath & "/Contents/Resources/fetch.scpt") & " " & quoted form of (root & "/src/UsageFetch.applescript")
	do shell script "plutil -replace LSUIElement -bool true " & plist
	do shell script "plutil -replace CFBundleIdentifier -string " & bundleID & " " & plist
	do shell script "plutil -replace CFBundleName -string UsageBar " & plist
	do shell script "codesign --force --deep --sign - " & q

	-- install: quit a running copy, replace ~/Applications/UsageBar.app, relaunch if it was running
	set installDir to (POSIX path of (path to home folder)) & "Applications"
	set installed to installDir & "/UsageBar.app"
	set wasRunning to (do shell script "pgrep -f 'UsageBar.app/Contents/MacOS/applet' >/dev/null && echo yes || echo no") is "yes"
	if wasRunning then
		do shell script "pkill -f 'UsageBar.app/Contents/MacOS/applet' || true"
		delay 1
	end if
	do shell script "mkdir -p " & quoted form of installDir & " && rm -rf " & quoted form of installed & " && ditto " & q & " " & quoted form of installed
	if wasRunning then do shell script "open " & quoted form of installed
	return "built " & appPath & linefeed & "installed " & installed
end run
