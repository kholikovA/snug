# Snug

A quiet menu bar for macOS 27. Pick which apps' icons you want to see all the time; the rest wait behind one arrow, a click away. Icons you never want can be switched off for good.

Snug does not make the menu bar overflow, so macOS's own `«` "Show Hidden Menu Bar Items" button does not appear.

## Install

1. Download `Snug.zip` from the [latest release](https://github.com/kholikovA/snug/releases/latest), unzip it and move Snug to Applications.
2. Open Snug. macOS blocks it the first time, because the app is not signed with a paid Apple certificate. Go to System Settings > Privacy & Security and press **Open Anyway**.
3. In Snug's window press **Allow access…** and allow the one folder it asks for.

Made for macOS 27 on Apple silicon, tested on macOS 27.3. It is new and lightly tested.

## How it works

macOS keeps a per-app "Allow in the Menu Bar" switch (System Settings > Menu Bar). Snug flips that switch for the apps you chose: off when the arrow is closed, on when you click it.

- **Always shown:** Snug leaves the app alone.
- **Behind the arrow:** hidden until you click the arrow, then hidden again after a few seconds.
- **Never shown:** stays off until you change it.

## What Snug changes on your Mac

One thing: the `isAllowed` value of the apps you placed, in Control Center's list at
`~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences`. Every other entry and field is written back exactly as it was read.

macOS protects that folder, so Snug asks for access to it once, on first run. That is the only permission it needs. Snug does not use Accessibility, does not read the screen, does not move the pointer and makes no network connections.

Quitting Snug switches the "behind the arrow" icons back on. **About > Uninstall Snug…** switches everything back on, removes Snug's settings and moves the app to the Trash. You can always undo Snug by hand in System Settings > Menu Bar.

## Limits

- The list Snug edits is not documented by Apple. A macOS update can change it; Snug then stops hiding and says so, it does not guess.
- Only apps are handled. Wi-Fi, battery, the clock and macOS's other icons are set in System Settings > Menu Bar.
- The settings list shows running apps that macOS says can use the menu bar. Some of them may have no icon up right now.
- Snug keeps its arrow right beside macOS's own icons, so hidden icons always open on its left. A new install finds that place the first time icons are hidden.
- After sleep, login or an app starting, macOS can briefly show an icon again before Snug switches it back off.

## Build

Command Line Tools are enough.

```sh
./build.sh              # build, install into /Applications, open
./build.sh --no-install # build into ./build only
./build.sh --release    # public zip in ./dist, signed ad hoc
```

A log is kept at `~/Library/Logs/Snug.log`.

## Credit

The method of switching icons through Control Center's list was learned from [Disbar](https://github.com/stuible/disbar) by Josh Stuible (MIT).

## Licence

MIT, see [LICENSE](LICENSE).
