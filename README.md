# claude-profiles

Run two or more Claude Desktop accounts side by side, each with its own window, icon color and taskbar button.
Unofficial: not affiliated with or supported by Anthropic. An app update can break it.

## Linux

Needs `claude-desktop`, Python 3 and Pillow (`python-pillow`). Tested on CachyOS with KDE Plasma (Wayland).

```bash
./claude-profile.sh install Work blue
./claude-profile.sh list
./claude-profile.sh uninstall Work                 # add --remove-data to delete the login too
```

To get its own taskbar button, each profile runs a private copy of the app's main binary and `app.asar` with only
the desktop name changed. Everything else is linked, `/usr` is not modified, and the copy is rebuilt on the first
launch after an update.

## Windows

Needs Claude Desktop. Not yet tested in this version.

```powershell
powershell -ExecutionPolicy Bypass -File .\claude-profile.ps1 install Work blue
powershell -ExecutionPolicy Bypass -File .\claude-profile.ps1 list
powershell -ExecutionPolicy Bypass -File .\claude-profile.ps1 uninstall Work     # add -RemoveData to delete the login too
```

## Signing in

Use **Continue with email** and type the emailed code into the app. Google sign-in and the emailed link open in your
main Claude window instead of the profile.

## /takeover

Installing a profile also installs the `takeover` skill (needs Python). When one account hits its limit, open another,
go to the same project folder in Claude Code and type `/takeover <title words>`. It reads the other conversation's
transcript and continues the work, without moving or editing it.

Colors: red, orange, yellow, green, teal, blue, indigo, purple, pink, or a hue from 0 to 360.

## Credits

Based on [claude-desktop-side-by-side](https://github.com/pdmoura/claude-desktop-side-by-side) by pdmoura (MIT).
