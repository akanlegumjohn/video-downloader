-- Video Downloader: asks for a link, then runs ytdl in Terminal
-- (Terminal is the app that has Full Disk Access, so it can use Chrome's sign-in).

on run
	set defaultURL to ""
	try
		set clip to (the clipboard as text)
		if clip starts with "http" then set defaultURL to clip
	end try

	set reply to display dialog "Paste the link of the video you want to download:" default answer defaultURL ¬
		with title "Video Downloader" buttons {"Cancel", "Audio only", "Download video"} ¬
		default button "Download video" cancel button "Cancel"

	set theURL to text returned of reply
	if theURL is "" then return

	set ytdlPath to (POSIX path of (path to home folder)) & ".local/bin/ytdl"
	set opts to "--reveal"
	if button returned of reply is "Audio only" then set opts to opts & " --audio"

	set cmd to "clear; " & quoted form of ytdlPath & " " & opts & " " & quoted form of theURL

	tell application "Terminal"
		activate
		do script cmd
	end tell
end run
