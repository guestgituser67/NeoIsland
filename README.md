# NeoIsland

A Dynamic Island for a MacBook without a notch. A small black pill sits at the top of the built-in display. Point at it to open it.

## Build and run

Open Terminal and run:

```bash
~/NeoIsland/build.sh
```

This compiles the app, signs it for this Mac and opens it. It needs only Apple's Command Line Tools, not Xcode. The finished app is `build/NeoIsland.app`, and you can open it from Finder like any other app.

To quit, click the capsule icon in the menu bar and choose **Quit NeoIsland**. **Settings…** is in the same menu. If the menu bar is too full to show the icon, open the app again from Finder and Settings appears.

## What it does

- **Music:** shows the song, artist and artwork from Music or Spotify, with previous, play/pause and next. It never opens either app.
- **Battery:** shows the percentage when the pill is open. It pops up briefly when you plug in, unplug or drop to 20%.
- **Timer:** 5, 15 or 25 minutes, or pick a length with − and + (hold to go faster), then press the orange button. The countdown shows in the small pill. At the end it rings and stays open until you press Dismiss.
- **Settings:** pill width, distance from the top, each feature on or off, hide in full screen, launch at login.

## Connecting music (once per app)

1. Open Music or Spotify.
2. Point at the pill and press **Connect**.
3. macOS asks whether NeoIsland may control the app. Press **Allow**.

If you pressed Don't Allow, the pill shows a **Settings** button. It opens Privacy & Security > Automation, where you can turn on Music or Spotify under NeoIsland.

macOS may ask again after you rebuild, because the rebuilt app has a new local signature.

## Good to know

- **Sleep:** time asleep counts towards a timer, but a sleeping Mac can't ring. If the timer ends while it sleeps, it rings on waking.
- **Full screen:** while the pill is hidden, a finished timer still rings, and the alert is waiting when you leave full screen.
- **Lid closed with an external display:** the pill is hidden, because it only lives on the built-in display.
- **Hidden menu bar:** if macOS is set to hide the menu bar on the desktop as well, a window filling the whole screen looks the same as a full-screen app, so the pill hides. Turn off "Hide in full-screen apps" if that bothers you.
- **Moving the app:** if you use Launch at login, turn it off before moving the folder, then on again afterwards.
- **Menu bar:** the pill covers the middle of the menu bar. If an app's menus reach that far, make the pill narrower or move it down in Settings.
- **Internet:** used only to download Spotify's album artwork.

## Tests

```bash
~/NeoIsland/test.sh
```

This takes a few seconds, briefly shows a second pill, and rings once. It also saves a picture of every state in `build/snapshots`.

`Tests/live_hover.swift` checks hovering and click-through on the running app. It moves your pointer for about ten seconds, so it isn't part of `test.sh`:

```bash
cd ~/NeoIsland && swiftc Tests/live_hover.swift -o build/live_hover && build/live_hover
```

## How the code is organised

| File | Job |
| --- | --- |
| `IslandController` | Decides when the pill is open, small or hidden; handles the mouse |
| `IslandPanel`, `IslandView`, `IslandGeometry`, `IslandModel` | The window, its drawing, its shape and its state |
| `BatteryMonitor`, `CountdownTimer`, `MusicController`, `MusicScripts` | The features |
| `BatteryViews`, `TimerViews`, `MusicViews` | How the features look |
| `Settings`, `SettingsWindow` | Saved choices and the Settings window |

The code avoids SwiftUI's `@State`, because in the macOS 27 SDK it needs a compiler plugin that comes only with Xcode. State lives in `ObservableObject` classes instead.

Song details come from Music's and Spotify's AppleScript interfaces. The apps also broadcast a notification when playback changes; NeoIsland uses it only as a cue to ask again. If a future version stops sending it, the pill still updates whenever you open it.

## Checklist to test by hand

**Island**
- [ ] The pill is centred, pure black, and looks right against your menu bar.
- [ ] It opens and closes smoothly, with a slight bounce and no flicker when you move slowly across its edges.
- [ ] Typing in another app carries on while you use the pill.
- [ ] It follows you to other Spaces, disappears in full screen and comes back afterwards.
- [ ] System Settings > Accessibility > Motion > Reduce Motion: the pill changes size without bouncing.

**Battery**
- [ ] Plug in and unplug the charger: a pop-up shows for about three seconds.

**Timer**
- [ ] Set a 1 minute timer with −. The countdown shows in the small pill, then it rings and Dismiss works.
- [ ] Start a timer, close the lid for a minute, open it: the time has moved on.

**Music**
- [ ] Play a song, press Connect, then Allow: title, artist and artwork appear.
- [ ] Previous, play/pause and next work, and the pill updates when you skip in the music app itself.
- [ ] Quit the music app: the pill clears and the app doesn't reopen.
- [ ] Repeat with Spotify, if you use it.

**Settings**
- [ ] Both sliders move the pill as you drag, and each feature switch works.
- [ ] Turn on Launch at login, then log out and back in.
- [ ] If you use an external display, plug it in and out: the pill stays on the MacBook's screen.
