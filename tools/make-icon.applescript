-- osascript tools/make-icon.applescript
use framework "Foundation"
use framework "AppKit"

on run
	set processInfo to current application's NSProcessInfo's processInfo()
	set scriptFile to processInfo's arguments()'s lastObject()
	set scriptURL to (current application's NSURL's fileURLWithPath:scriptFile)'s URLByResolvingSymlinksInPath()
	set projectURL to scriptURL's URLByDeletingLastPathComponent()'s URLByDeletingLastPathComponent()
	set assetsDir to (projectURL's |path|() as text) & "/assets"
	set fileManager to current application's NSFileManager's defaultManager()
	set tempDir to my runCommand("/usr/bin/mktemp", {"-d", (current application's NSTemporaryDirectory() as text) & "usagebar-icon.XXXXXXXX"})
	try
		set iconsetDir to tempDir & "/UsageBar.iconset"
		my makeDirectory(iconsetDir)
		set iconSizes to {{16, {"icon_16x16"}}, ¬
			{32, {"icon_16x16@2x", "icon_32x32"}}, ¬
			{64, {"icon_32x32@2x"}}, ¬
			{128, {"icon_128x128"}}, ¬
			{256, {"icon_128x128@2x", "icon_256x256"}}, ¬
			{512, {"icon_256x256@2x", "icon_512x512"}}, ¬
			{1024, {"icon_512x512@2x"}}}
		repeat with iconSize in iconSizes
			set {pixelSize, iconNames} to contents of iconSize
			set pngData to my renderIcon(pixelSize)
			repeat with iconName in iconNames
				my writeData(pngData, iconsetDir & "/" & iconName & ".png")
			end repeat
		end repeat
		set iconPath to tempDir & "/UsageBar.icns"
		my runCommand("/usr/bin/iconutil", {"-c", "icns", "-o", iconPath, iconsetDir})
		my makeDirectory(assetsDir)
		my writeData(current application's NSData's dataWithContentsOfFile:iconPath, assetsDir & "/UsageBar.icns")
		set masterPath to iconsetDir & "/icon_512x512@2x.png"
		my writeData(current application's NSData's dataWithContentsOfFile:masterPath, assetsDir & "/UsageBar-1024.png")
	on error failureMessage number failureNumber
		fileManager's removeItemAtPath:tempDir |error|:(missing value)
		error failureMessage number failureNumber
	end try
	fileManager's removeItemAtPath:tempDir |error|:(missing value)
	return "Wrote assets/UsageBar.icns and assets/UsageBar-1024.png"
end run

on renderIcon(pixelSize)
	set iconScale to pixelSize / 1024
	set bitmapRep to current application's NSBitmapImageRep's alloc()'s ¬
		initWithBitmapDataPlanes:(missing value) pixelsWide:pixelSize pixelsHigh:pixelSize ¬
			bitsPerSample:8 samplesPerPixel:4 hasAlpha:true isPlanar:false ¬
			colorSpaceName:(current application's NSCalibratedRGBColorSpace) bytesPerRow:0 bitsPerPixel:0
	set graphicsClass to current application's NSGraphicsContext
	graphicsClass's saveGraphicsState()
	try
		graphicsClass's setCurrentContext:(graphicsClass's graphicsContextWithBitmapImageRep:bitmapRep)
		set bodyPath to my iconBody(iconScale)
		my drawBody(bodyPath, iconScale)
		my drawBars(pixelSize, iconScale)
	on error failureMessage number failureNumber
		graphicsClass's restoreGraphicsState()
		error failureMessage number failureNumber
	end try
	graphicsClass's restoreGraphicsState()
	return bitmapRep's representationUsingType:(current application's NSBitmapImageFileTypePNG) |properties|:(current application's NSDictionary's dictionary())
end renderIcon

on iconBody(iconScale)
	-- Two tangent curves per corner give the body a continuous rounded outline.
	-- Coordinates describe an 824-pixel body inset by 100 on the master canvas.
	set bodyPath to current application's NSBezierPath's bezierPath()
	bodyPath's moveToPoint:{285, 100}
	bodyPath's lineToPoint:{739, 100}
	bodyPath's curveToPoint:{878, 146} controlPoint1:{798, 100} controlPoint2:{841, 109}
	bodyPath's curveToPoint:{924, 285} controlPoint1:{915, 183} controlPoint2:{924, 226}
	bodyPath's lineToPoint:{924, 739}
	bodyPath's curveToPoint:{878, 878} controlPoint1:{924, 798} controlPoint2:{915, 841}
	bodyPath's curveToPoint:{739, 924} controlPoint1:{841, 915} controlPoint2:{798, 924}
	bodyPath's lineToPoint:{285, 924}
	bodyPath's curveToPoint:{146, 878} controlPoint1:{226, 924} controlPoint2:{183, 915}
	bodyPath's curveToPoint:{100, 739} controlPoint1:{109, 841} controlPoint2:{100, 798}
	bodyPath's lineToPoint:{100, 285}
	bodyPath's curveToPoint:{146, 146} controlPoint1:{100, 226} controlPoint2:{109, 183}
	bodyPath's curveToPoint:{285, 100} controlPoint1:{183, 109} controlPoint2:{226, 100}
	bodyPath's closePath()
	set scaleTransform to current application's NSAffineTransform's transform()
	scaleTransform's scaleBy:iconScale
	bodyPath's transformUsingAffineTransform:scaleTransform
	return bodyPath
end iconBody

on drawBody(bodyPath, iconScale)
	current application's NSGraphicsContext's saveGraphicsState()
	set bodyShadow to current application's NSShadow's alloc()'s init()
	bodyShadow's setShadowColor:(current application's NSColor's colorWithWhite:0 alpha:0.33)
	bodyShadow's setShadowOffset:{0, -18 * iconScale}
	bodyShadow's setShadowBlurRadius:(24 * iconScale)
	bodyShadow's |set|()
	(my rgb(28, 28, 30))'s setFill()
	bodyPath's fill()
	current application's NSGraphicsContext's restoreGraphicsState()
	set bodyGradient to current application's NSGradient's alloc()'s initWithStartingColor:(my rgb(28, 28, 30)) endingColor:(my rgb(44, 44, 46))
	bodyGradient's drawInBezierPath:bodyPath angle:90
end drawBody

on drawBars(pixelSize, iconScale)
	set barWidth to 640 * iconScale
	set barHeight to 108 * iconScale
	set barGap to 72 * iconScale
	if pixelSize ≤ 32 then
		-- Align the rows to whole pixels at 16 and 32 for clear gaps.
		set barHeight to pixelSize / 8
		set barGap to pixelSize / 16
	end if
	set barX to (pixelSize - barWidth) / 2
	set barY to (pixelSize + barHeight) / 2 + barGap
	set trackColor to current application's NSColor's colorWithSRGBRed:1 green:1 blue:1 alpha:0.17
	set barStyles to {{0.72, 230, 128, 92}, {0.38, 77, 182, 194}, {0.86, 110, 155, 255}}
	repeat with barStyle in barStyles
		set {remainingFraction, redValue, greenValue, blueValue} to contents of barStyle
		my fillCapsule(barX, barY, barWidth, barHeight, trackColor)
		my fillCapsule(barX, barY, barWidth * remainingFraction, barHeight, my rgb(redValue, greenValue, blueValue))
		set barY to barY - barHeight - barGap
	end repeat
end drawBars

on fillCapsule(barX, barY, barWidth, barHeight, fillColor)
	set cornerRadius to barHeight / 2
	fillColor's setFill()
	(current application's NSBezierPath's bezierPathWithRoundedRect:{{barX, barY}, {barWidth, barHeight}} xRadius:cornerRadius yRadius:cornerRadius)'s fill()
end fillCapsule

on rgb(redValue, greenValue, blueValue)
	return current application's NSColor's colorWithSRGBRed:(redValue / 255) green:(greenValue / 255) blue:(blueValue / 255) alpha:1
end rgb

on makeDirectory(directoryPath)
	set {created, directoryError} to current application's NSFileManager's defaultManager()'s ¬
		createDirectoryAtPath:directoryPath withIntermediateDirectories:true attributes:(missing value) |error|:(reference)
	if not created then error (directoryError's localizedDescription() as text)
end makeDirectory

on writeData(fileData, filePath)
	if fileData is missing value then error "Could not generate " & filePath
	if not (fileData's writeToFile:filePath atomically:true) then error "Could not write " & filePath
end writeData

on runCommand(executablePath, commandArguments)
	set outputPipe to current application's NSPipe's pipe()
	set childTask to current application's NSTask's alloc()'s init()
	childTask's setLaunchPath:executablePath
	childTask's setArguments:commandArguments
	childTask's setStandardOutput:outputPipe
	childTask's setStandardError:outputPipe
	childTask's |launch|()
	set outputBytes to outputPipe's fileHandleForReading()'s readDataToEndOfFile()
	childTask's waitUntilExit()
	set outputText to current application's NSString's alloc()'s initWithData:outputBytes encoding:4
	set commandOutput to (outputText's stringByTrimmingCharactersInSet:(current application's NSCharacterSet's newlineCharacterSet())) as text
	set exitStatus to childTask's terminationStatus() as integer
	if exitStatus is not 0 then error executablePath & " exited " & exitStatus & linefeed & commandOutput
	return commandOutput
end runCommand
