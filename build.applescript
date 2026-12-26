use framework "Foundation"
use framework "AppKit"

-- osascript build.applescript [install-directory]
property bundleID : "local.usagebar.UsageBar"
property appVersion : "1.0.0"
property oldBundleID : "local.applescriptutils.UsageBar"
property backupRetainedError : 9001

on run scriptArguments
	set processInfo to current application's NSProcessInfo's processInfo()
	set commandArguments to processInfo's arguments() as list
	set scriptFile to item ((count commandArguments) - (count scriptArguments)) of commandArguments
	set scriptURL to (current application's NSURL's fileURLWithPath:scriptFile)'s URLByResolvingSymlinksInPath()
	set projectDir to scriptURL's URLByDeletingLastPathComponent()'s |path|() as text

	-- The inner invocation runs entirely under one per-user lock, including relaunch.
	if (count scriptArguments) = 3 and item 1 of scriptArguments is "--locked" then
		return my buildAndInstall(projectDir, item 2 of scriptArguments, item 3 of scriptArguments is "migrate")
	end if
	if (count scriptArguments) > 1 then error "Usage: osascript build.applescript [install-directory]"
	if scriptArguments is {} then
		set installDir to (current application's NSHomeDirectory() as text) & "/Applications"
		set migrationMode to "migrate"
	else
		if item 1 of scriptArguments is "" then error "The install directory must not be empty."
		set directoryArgument to (current application's NSString's stringWithString:(item 1 of scriptArguments))'s stringByExpandingTildeInPath()
		set installDir to (current application's NSURL's fileURLWithPath:directoryArgument isDirectory:true)'s absoluteURL()'s |path|() as text
		set migrationMode to "skip"
	end if
	set lockDir to my runCommand("/usr/bin/getconf", {"DARWIN_USER_TEMP_DIR"})
	set lockPath to lockDir & "usagebar-build.lock"
	return my runCommand("/usr/bin/lockf", {"-k", lockPath, "/usr/bin/osascript", scriptURL's |path|() as text, "--locked", installDir, migrationMode})
end run

on buildAndInstall(projectDir, installDir, migratePrefs)
	set buildDir to projectDir & "/build"
	my runCommand("/bin/mkdir", {"-p", buildDir, installDir})
	set buildDir to my canonicalDirectory(buildDir)
	set installDir to my canonicalDirectory(installDir)
	set buildPath to buildDir & "/UsageBar.app"
	set installedPath to installDir & "/UsageBar.app"
	set buildStageDir to my runCommand("/usr/bin/mktemp", {"-d", buildDir & "/.usagebar-build.XXXXXXXX"})
	set installStageDir to buildStageDir
	try
		set stagedBuild to buildStageDir & "/UsageBar.app"
		my compileBundle(projectDir, stagedBuild)
		considering case
			if installDir is not buildDir then
				set installStageDir to my runCommand("/usr/bin/mktemp", {"-d", installDir & "/.usagebar-install.XXXXXXXX"})
				my runCommand("/usr/bin/ditto", {stagedBuild, installStageDir & "/UsageBar.app"})
				my verifyBundle(installStageDir & "/UsageBar.app")
			end if
		end considering
		if migratePrefs then my migrateDefaults(buildStageDir)
		if installStageDir is not buildStageDir then my publishBundle(stagedBuild, buildPath, my publicationFlag(buildPath))
		my installBundle(installStageDir & "/UsageBar.app", installedPath)
	on error failureMessage number failureNumber
		if buildStageDir is not installStageDir then my discardStage(buildStageDir)
		if failureNumber is not backupRetainedError then my discardStage(installStageDir)
		error failureMessage number failureNumber
	end try
	if buildStageDir is not installStageDir then my discardStage(buildStageDir)
	my discardStage(installStageDir)
	return "built " & buildPath & linefeed & "installed " & installedPath
end buildAndInstall

on compileBundle(projectDir, stagedPath)
	set contentsPath to stagedPath & "/Contents"
	set plistPath to contentsPath & "/Info.plist"
	my runCommand("/usr/bin/osacompile", {"-s", "-o", stagedPath, projectDir & "/src/UsageBar.applescript"})
	my runCommand("/usr/bin/osacompile", {"-o", contentsPath & "/Resources/fetch.scpt", projectDir & "/src/UsageFetch.applescript"})
	my runCommand("/usr/bin/plutil", {"-replace", "LSUIElement", "-bool", "true", plistPath})
	my runCommand("/usr/bin/plutil", {"-replace", "CFBundleIdentifier", "-string", bundleID, plistPath})
	my runCommand("/usr/bin/plutil", {"-replace", "CFBundleName", "-string", "UsageBar", plistPath})
	my runCommand("/usr/bin/plutil", {"-replace", "CFBundleShortVersionString", "-string", appVersion, plistPath})
	my runCommand("/usr/bin/plutil", {"-replace", "CFBundleVersion", "-string", appVersion, plistPath})
	my runCommand("/bin/cp", {projectDir & "/assets/UsageBar.icns", contentsPath & "/Resources/applet.icns"})
	-- The copy inherits the quarantine mark of a source ZIP downloaded in a browser.
	my runCommand("/usr/bin/xattr", {"-c", contentsPath & "/Resources/applet.icns"})
	my runCommand("/bin/rm", {"-f", contentsPath & "/Resources/Assets.car"})
	my runCommand("/usr/bin/plutil", {"-replace", "CFBundleIconFile", "-string", "applet.icns", plistPath})
	set bundleInfo to current application's NSDictionary's dictionaryWithContentsOfFile:plistPath
	-- osacompile declares camera, contacts, photos and more. UsageBar uses none of them.
	repeat with keyRef in (bundleInfo's allKeys() as list)
		if (contents of keyRef) ends with "UsageDescription" then my runCommand("/usr/bin/plutil", {"-remove", contents of keyRef, plistPath})
	end repeat
	if (bundleInfo's objectForKey:"CFBundleIconName") is not missing value then
		my runCommand("/usr/bin/plutil", {"-remove", "CFBundleIconName", plistPath})
	end if
	-- osascript saves a writable script back after each run, which would break the signature.
	my runCommand("/bin/chmod", {"a-w", contentsPath & "/Resources/fetch.scpt"})
	my runCommand("/usr/bin/codesign", {"--force", "--deep", "--sign", "-", stagedPath})
	my verifyBundle(stagedPath)
end compileBundle

on verifyBundle(bundlePath)
	set fileManager to current application's NSFileManager's defaultManager()
	if not (fileManager's isExecutableFileAtPath:(bundlePath & "/Contents/MacOS/applet")) then error "Missing applet executable in " & bundlePath
	if not (fileManager's isReadableFileAtPath:(bundlePath & "/Contents/Resources/Scripts/main.scpt")) then error "Missing compiled applet in " & bundlePath
	if not (fileManager's isReadableFileAtPath:(bundlePath & "/Contents/Resources/fetch.scpt")) then error "Missing compiled fetcher in " & bundlePath
	my runCommand("/usr/bin/codesign", {"--verify", "--deep", "--strict", bundlePath})
end verifyBundle

on migrateDefaults(stageDir)
	try
		my runCommand("/usr/bin/defaults", {"read", bundleID})
		return
	end try
	try
		my runCommand("/usr/bin/defaults", {"read", oldBundleID})
	on error
		return
	end try
	set legacyPlist to stageDir & "/legacy.plist"
	my runCommand("/usr/bin/defaults", {"export", oldBundleID, legacyPlist})
	my runCommand("/usr/bin/defaults", {"import", bundleID, legacyPlist})
end migrateDefaults

on installBundle(stagedPath, installedPath)
	set renameFlag to my publicationFlag(installedPath)
	set runningCopies to my matchingRunningApps(installedPath)
	set restartNeeded to runningCopies is not {}
	if restartNeeded then
		if renameFlag = 4 then error "Cannot restart a running app whose bundle is missing at " & installedPath
		my quitCopies(runningCopies, installedPath)
	end if
	try
		my publishBundle(stagedPath, installedPath, renameFlag)
	on error failureMessage number failureNumber
		if restartNeeded then my restartPrevious(installedPath, failureMessage)
		error failureMessage number failureNumber
	end try
	if restartNeeded then
		try
			my launchCopy(installedPath)
		on error failureMessage number failureNumber
			try
				-- A successful swap left the previous app at the staging path.
				my publishBundle(stagedPath, installedPath, 2)
			on error rollbackMessage
				error failureMessage & linefeed & rollbackMessage & linefeed & "Previous app retained at " & stagedPath number backupRetainedError
			end try
			my restartPrevious(installedPath, failureMessage)
			error failureMessage & linefeed & "Restored the previous app at " & installedPath number failureNumber
		end try
	end if
end installBundle

on matchesBundle(bundleURL, installedPath)
	if bundleURL is missing value then return false
	-- Resolve parent aliases such as /var and /private/var, but do not follow
	-- a symlink at the install path that points at a different app.
	set installedURL to current application's NSURL's fileURLWithPath:installedPath
	set parentPath to my physicalPath(installedURL's URLByDeletingLastPathComponent())
	set expectedPath to parentPath's stringByAppendingPathComponent:(installedURL's lastPathComponent())
	set runningPath to my physicalPath(bundleURL)
	return (runningPath's isEqualToString:expectedPath) as boolean
end matchesBundle

on matchingRunningApps(installedPath)
	set runningCopies to {}
	set workspace to current application's NSWorkspace's sharedWorkspace()
	repeat with candidate in (workspace's runningApplications() as list)
		set runningApp to contents of candidate
		if (runningApp's processIdentifier() as integer) > 0 and not (runningApp's isTerminated()) then
			if my matchesBundle(runningApp's bundleURL(), installedPath) then set end of runningCopies to runningApp
		end if
	end repeat
	return runningCopies
end matchingRunningApps

on quitCopies(runningCopies, installedPath)
	repeat with candidate in runningCopies
		set runningApp to contents of candidate
		runningApp's terminate()
	end repeat
	set stopDeadline to (current application's NSProcessInfo's processInfo()'s systemUptime() as real) + 5
	set runLoop to current application's NSRunLoop's currentRunLoop()
	repeat with candidate in runningCopies
		set runningApp to contents of candidate
		repeat until runningApp's isTerminated()
			if (current application's NSProcessInfo's processInfo()'s systemUptime() as real) ≥ stopDeadline then error "Timed out waiting for PID " & (runningApp's processIdentifier() as integer) & " to quit: " & installedPath
			runLoop's runUntilDate:(current application's NSDate's dateWithTimeIntervalSinceNow:0.1)
		end repeat
	end repeat
	if my matchingRunningApps(installedPath) is not {} then error "Another instance started while updating " & installedPath
end quitCopies

on launchCopy(installedPath)
	set appURL to current application's NSURL's fileURLWithPath:installedPath
	set workspace to current application's NSWorkspace's sharedWorkspace()
	-- NSWorkspaceLaunchNewInstance selects this URL even with another copy running.
	set {launchedApp, launchError} to workspace's launchApplicationAtURL:appURL options:524288 configuration:(current application's NSDictionary's dictionary()) |error|:(reference)
	if launchedApp is missing value then
		if launchError is missing value then error "Could not launch " & installedPath
		error "Could not launch " & installedPath & ": " & (launchError's localizedDescription() as text)
	end if
	if not (my matchesBundle(launchedApp's bundleURL(), installedPath)) or (launchedApp's processIdentifier() as integer) ≤ 0 or (launchedApp's isTerminated()) then error "Launch did not start the app at " & installedPath
end launchCopy

on restartPrevious(installedPath, failureMessage)
	try
		if my matchingRunningApps(installedPath) is {} then my launchCopy(installedPath)
	on error restartMessage
		error failureMessage & linefeed & "The previous bundle remains installed. " & restartMessage
	end try
end restartPrevious

on publicationFlag(destinationPath)
	set fileManager to current application's NSFileManager's defaultManager()
	if (fileManager's attributesOfItemAtPath:destinationPath |error|:(missing value)) is missing value then return 4 -- RENAME_EXCL
	return 2 -- RENAME_SWAP
end publicationFlag

on publishBundle(stagedPath, destinationPath, renameFlag)
	-- The staging directory lives on the destination volume. Neither rename
	-- mode deletes or overwrites a bundle on failure.
	set renameScript to "function run(argv) {
    ObjC.import('Foundation');
    ObjC.bindFunction('renamex_np', ['int', ['char *', 'char *', 'unsigned int']]);
    ObjC.bindFunction('__error', ['int *', []]);
    ObjC.bindFunction('strerror', ['char *', ['int']]);
    if ($.renamex_np(argv[0], argv[1], Number(argv[2])) !== 0) {
        var reason = $.strerror($.__error()[0]);
        throw Error('Could not publish ' + argv[1] + ': ' + reason);
    }
}"
	my runCommand("/usr/bin/osascript", {"-l", "JavaScript", "-e", renameScript, stagedPath, destinationPath, renameFlag as text})
end publishBundle

on canonicalDirectory(directoryPath)
	return my physicalPath(current application's NSURL's fileURLWithPath:directoryPath isDirectory:true) as text
end canonicalDirectory

on physicalPath(fileURL)
	set resolvedURL to fileURL's URLByResolvingSymlinksInPath()
	-- Recover the filesystem's spelling on case-insensitive volumes.
	set referenceURL to resolvedURL's fileReferenceURL()
	if referenceURL is not missing value then set resolvedURL to referenceURL's filePathURL()
	return resolvedURL's |path|()
end physicalPath

on discardStage(stageDir)
	current application's NSFileManager's defaultManager()'s removeItemAtPath:stageDir |error|:(missing value)
end discardStage

on runCommand(executablePath, commandArguments)
	set childTask to current application's NSTask's alloc()'s init()
	set combinedPipe to current application's NSPipe's pipe()
	childTask's setLaunchPath:executablePath
	childTask's setArguments:commandArguments
	childTask's setStandardOutput:combinedPipe
	childTask's setStandardError:combinedPipe
	childTask's |launch|()
	set outputBytes to combinedPipe's fileHandleForReading()'s readDataToEndOfFile()
	childTask's waitUntilExit()
	set outputText to current application's NSString's alloc()'s initWithData:outputBytes encoding:4
	set commandOutput to ""
	if outputText is not missing value then set commandOutput to (outputText's stringByTrimmingCharactersInSet:(current application's NSCharacterSet's newlineCharacterSet())) as text
	set exitStatus to childTask's terminationStatus() as integer
	if exitStatus is not 0 then error executablePath & " exited " & exitStatus & linefeed & commandOutput
	return commandOutput
end runCommand
