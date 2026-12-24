# NeoIsland

A Dynamic Island for a MacBook without a notch. A small black pill sits at the top of the built-in display. Point at it to open it and see your music, battery, timer, next event and more.

NeoIsland is an independent project. It is not affiliated with, endorsed by or sponsored by Apple. Apple, MacBook, macOS and Dynamic Island are trademarks of Apple Inc.

<!-- Screenshot: save a picture as docs/screenshot.png, then replace the line below with:
![NeoIsland opened](docs/screenshot.png)
-->
*Screenshot coming soon.*

## Features

- **Music:** shows the song, artist and artwork from Music or Spotify, with previous, play/pause and next. It never opens either app.
- **Battery:** shows the percentage when the pill is open. It pops up briefly when you plug in, unplug or drop to 20%. Click it to turn Low Power Mode on or off, after an [optional setup step](#low-power-mode-button). It is yellow while Low Power Mode is on.
- **Timer:** 1 or 5 minutes, or pick a length with − and + (hold to go faster), then press the orange button. The countdown shows in the small pill. At the end it rings and stays open until you press Dismiss.
- **Classes:** your current class with the time left, the next one with its room, and a reminder before each class.
- **Calendar:** your next event with a countdown, a pop-up ten minutes before, and a Join button for Zoom, Meet and Teams calls. Click an event to open it in Google Calendar.
- **Dictation:** press the microphone button or Control-Option-D, talk, and press it again. The words appear in the pill as you speak, then go in where your cursor was. Escape cancels.
- **Claude Code:** shows when Claude is working, has finished, or is waiting for you.
- **File shelf:** drag files onto the pill to keep them handy. Open the pill to drag them out again, one at a time or all together, or send them with AirDrop.
- **Liquid effects:** the pill reaches for a file you drag near it, gulps when you drop it in, and dents a little when your pointer hits its edge. Choose Off, Subtle or Playful in Settings. They are always off while macOS's Reduce Motion is on.
- **Settings:** pill width, distance from the top, liquid effects, each feature on or off, your calendars, the dictation shortcut, hide in full screen, launch at login.

## Requirements

- A MacBook. It is designed for one without a notch, and the pill only appears on the built-in display.
- macOS 14 or later. Dictation needs macOS 26 or later, with your language's speech model already on the Mac.
- Apple's Command Line Tools with the macOS 26 SDK or later, to build it. Xcode isn't needed.
- It has been tested only on an Apple silicon Mac running macOS 27.

## Install

There is no download: you build it from source on your own Mac.

1. Install Apple's Command Line Tools, if you don't have them:

```bash
xcode-select --install
```

2. Get the code. The other instructions here assume it is in `~/NeoIsland`:

```bash
git clone https://github.com/guestgituser67/NeoIsland.git ~/NeoIsland
```

3. Build it:

```bash
~/NeoIsland/build.sh
```

This compiles the app, signs it for your Mac and opens it. The finished app is `build/NeoIsland.app`, and you can open it from Finder like any other app.

To quit, click the capsule icon in the menu bar and choose **Quit NeoIsland**. **Settings…** is in the same menu. If the menu bar is too full to show the icon, open the app again from Finder and Settings appears.

To update, run `git -C ~/NeoIsland pull` and then `build.sh` again.

### Optional: a signing certificate of your own

You don't need this. Without a certificate the app works, but macOS treats every rebuild as a new app and you have to give it its permissions again.

To avoid that, make a certificate on your own Mac. No certificate comes with this project, and you don't need an Apple developer account.

1. Open Keychain Access:

```bash
open -b com.apple.keychainaccess
```

2. In the menu bar choose **Keychain Access > Certificate Assistant > Create a Certificate…**
3. Name it exactly **NeoIsland Local Signing**, set **Identity Type** to **Self-Signed Root** and **Certificate Type** to **Code Signing**, then press **Create**. A certificate made this way lasts a year unless you choose to override the defaults.
4. Run `build.sh` again. If macOS asks whether `codesign` may use the key, choose **Always Allow**.

Keep it to yourself: an app signed with it could pass as NeoIsland and use its permissions. To remove it:

```bash
security delete-identity -c "NeoIsland Local Signing" ~/Library/Keychains/login.keychain-db
```

## Permissions

NeoIsland asks only when a feature needs something, and every one of these is optional.

| Permission | Why |
| --- | --- |
| Automation (Music, Spotify) | To show the current song and to play, pause and skip |
| Microphone | To hear you while you dictate. Nothing is recorded or saved |
| Accessibility | To press Command-V, which puts dictated words where your cursor is |
| Keychain | To keep your private calendar links |

It uses the internet only to download Spotify's album artwork and the calendars you add. The Claude Code feature also needs hooks added to Claude Code's settings by hand; see [Claude Code status](#claude-code-status).

The [Low Power Mode button](#low-power-mode-button) also needs a rule that you add yourself, if you want it.

## Uninstall

1. In NeoIsland's Settings, turn off **Launch at login**, then quit the app.
2. If you added the Claude Code hooks, remove them:

```bash
~/NeoIsland/remove-claude-hooks.sh
```

3. Delete its settings, class schedule, saved files list, calendar links and permissions. A command that finds nothing to delete just says so.

```bash
defaults delete local.neoisland.NeoIsland
```

```bash
security delete-generic-password -s local.neoisland.NeoIsland.calendars
```

```bash
tccutil reset All local.neoisland.NeoIsland
```

```bash
rm -rf ~/Library/Application\ Support/NeoIsland
```

4. If you made a signing certificate, remove it with the command above.
5. If you set up the Low Power Mode button, remove its rule:

```bash
sudo rm /etc/sudoers.d/neoisland-low-power
```

6. Delete the `~/NeoIsland` folder.

## Low Power Mode button

This is optional. Without it the battery still shows its level and turns yellow in Low Power Mode, and clicking it only tells you about this step. To make it a plain label again, turn off **Battery switches Low Power Mode** in Settings.

macOS lets only an administrator switch Low Power Mode, and Shortcuts on the Mac has no action for it. So the button needs a rule that lets your account, and no other, run exactly two commands without a password:

```
/usr/bin/pmset -a lowpowermode 0
/usr/bin/pmset -a lowpowermode 1
```

The rule goes in a file of its own, `/etc/sudoers.d/neoisland-low-power`. NeoIsland never sees your password. Any other program you run could use the rule too, but only to switch Low Power Mode.

1. Write the rule to a temporary file. This fills in your user name:

```bash
echo "$(id -un) ALL=(root) NOPASSWD: /usr/bin/pmset -a lowpowermode 0, /usr/bin/pmset -a lowpowermode 1" > "$TMPDIR/neoisland-low-power"
```

2. Read it, to see what you are allowing:

```bash
cat "$TMPDIR/neoisland-low-power"
```

3. Check it, and install it only if it is valid. macOS asks for your password:

```bash
visudo -cf "$TMPDIR/neoisland-low-power" && sudo install -o root -g wheel -m 0440 "$TMPDIR/neoisland-low-power" /etc/sudoers.d/neoisland-low-power
```

To undo it:

```bash
sudo rm /etc/sudoers.d/neoisland-low-power
```

The button switches Low Power Mode for both battery and power adapter. If System Settings > Battery was set to "Only on Battery" or "Only on Power Adapter", it becomes "Always" or "Never".

## Connecting music (once per app)

1. Open Music or Spotify.
2. Point at the pill and press **Connect**.
3. macOS asks whether NeoIsland may control the app. Press **Allow**.

If you pressed Don't Allow, the pill shows a **Settings** button. It opens Privacy & Security > Automation, where you can turn on Music or Spotify under NeoIsland.

macOS may ask again after you rebuild, because the rebuilt app has a new local signature.

## Adding a calendar

1. In Google Calendar on the web, open **Settings**, choose the calendar on the left, and find **Secret address in iCal format**. Copy it. Other calendar services have a similar iCal link.
2. In NeoIsland's Settings, under **Calendars**, paste it into **iCal link** and press **Add Calendar**.

Treat the link like a password: anyone who has it can read that calendar. NeoIsland keeps links in your Keychain, never shows them again and never writes your events to disk. If a link ever gets out, reset it in Google Calendar.

After you rebuild the app, macOS asks once whether NeoIsland may use the saved links, because the rebuilt app looks new to it. Enter your Mac password and press **Always Allow**.

Calendars refresh every five minutes, on waking, and when you press **Refresh Now**. If one can't be reached, its last events stay on show and Settings says what is wrong. Google itself can take a while to put changes into an iCal link; NeoIsland can't speed that up.

Invitations you declined are hidden when NeoIsland can tell whose calendar it is, which it can for your main Google calendar.

## Adding your classes

In Settings, under **Classes**, press **Add Class** and fill in its name, room, times and days. Classes repeat every week. If one meets at different times on different days, add it once for each time.

Before each class a short reminder pops up, and the small pill counts down. Choose 3, 5 or 10 minutes, or turn it off. After the day's last class nothing shows until the next school day. For holidays, turn on **On a break** and choose the day school starts again.

Your schedule is kept only in the app's settings on this Mac. It has nothing to do with the calendars above.

## Dictation

Your voice is turned into text by macOS itself, on this Mac. Apple says this recogniser never sends sound to its servers, and NeoIsland has no online alternative: if your language isn't available on this Mac, it says so instead. Nothing is recorded or saved. It needs macOS 26 or later.

It needs two permissions:

1. **Microphone:** macOS asks the first time you dictate. The microphone is on only while the pill shows a red microphone and the waveform.
2. **Accessibility:** this lets NeoIsland press Command-V for you. After your first dictation, press **Allow** in the pill, then switch NeoIsland on in the window macOS opens. Without it, your words are copied instead and you press Command-V yourself.

To insert text, NeoIsland borrows the clipboard for under a second and then puts back what was there. If it isn't sure the text belongs where the cursor is, it copies the text and says so. It never types into password fields.

You can change the shortcut in Settings. If another app uses the same one, choose a different one there: macOS doesn't tell NeoIsland about such clashes.

## Claude Code status

Claude Code can run a small command at certain moments, called a hook. NeoIsland uses hooks to learn that Claude is working, has finished or needs you.

To set it up, the `hooks` in `Resources/claude-settings-hooks.json` have to be added to `~/.claude/settings.json`. If that file already has hooks, add these beside them; don't replace them. To remove them again, run `~/NeoIsland/remove-claude-hooks.sh`, which leaves any other hooks and settings alone. It covers Claude Code in the terminal, in editors and in the Claude app on this Mac, but not cloud sessions.

- **Private:** the hook notes one word, such as `working`, with Claude Code's process number and the session's random id. It never stores or shows your prompts, code or folder names, and nothing leaves this Mac.
- **Never in the way:** the hooks run in the background and print nothing. While NeoIsland is closed they still leave their one-word notes, so the pill is right when you open it again. Switch Claude Code off in Settings and they do nothing at all; do that before you delete the app.
- **Known limit:** Claude Code doesn't announce that you approved something. If you allow a long command, the pill says "Your turn" until that command ends.

"Finished" goes away 60 seconds after Claude finished, or when you send the next message. In Settings you can choose 15, 30, 60 or 90 seconds.

## File shelf

The shelf remembers where your files are. It never moves, changes, copies or deletes them, and taking a file off the shelf, or pressing Clear, only makes the shelf forget it. If you rename or move a file, the shelf finds it again the next time you open the pill. (If you give another file the old name before that, the shelf takes that one instead.) A file that was deleted, or is on a disk that isn't connected, is dimmed.

Files stay on the shelf after you drag them out, until you take them off with the small cross or Clear.

Pictures dragged straight from Photos, Mail or a web page often aren't files yet, so the shelf can't remember them. Save them to a folder first.

Pressing AirDrop makes NeoIsland the active app for a moment, because macOS needs that to show its AirDrop window. Afterwards you are back where you were.

## When several things happen at once

The small pill shows the most urgent one, in this order: a class that is about to start, a timer or event in its last two minutes, Claude waiting for you, an event in the next ten minutes or a running timer (whichever ends first), Claude working or finished, a paused timer, music, files on the shelf. Open the pill to see the rest. While you dictate, the pill shows only that, so you always know the microphone is on.

## Good to know

- **Sleep:** time asleep counts towards a timer, but a sleeping Mac can't ring. If the timer ends while it sleeps, it rings on waking.
- **Full screen:** while the pill is hidden, a finished timer still rings, and the alert is waiting when you leave full screen.
- **Lid closed with an external display:** the pill is hidden, because it only lives on the built-in display.
- **Hidden menu bar:** if macOS is set to hide the menu bar on the desktop as well, a window filling the whole screen looks the same as a full-screen app, so the pill hides. Turn off "Hide in full-screen apps" if that bothers you.
- **Moving the app:** if you use Launch at login, turn it off before moving the folder, then on again afterwards.
- **Menu bar:** the pill covers the middle of the menu bar. If an app's menus reach that far, make the pill narrower or move it down in Settings.
- **Internet:** used only to download Spotify's album artwork and the calendars you add.

# Developer notes

## Keeping permissions after a rebuild

macOS recognises an app by its signature. `build.sh` signs with a certificate named **NeoIsland Local Signing** if your login Keychain has one (see [Install](#optional-a-signing-certificate-of-your-own)), and otherwise without a certificate, so that every rebuild looks like a new app. If Accessibility looks switched on but doesn't work, remove NeoIsland from that list with the − button and allow it again.

macOS may still ask about saved calendar links after a rebuild, because the Keychain checks more than the signature.

## Tests

```bash
~/NeoIsland/test.sh
```

This takes about 20 seconds, briefly shows a second pill, and rings once. It also saves a picture of every state in `build/snapshots`.

`Tests/live_hover.swift` checks hovering and click-through on the running app. It moves your pointer for about ten seconds, so it isn't part of `test.sh`:

```bash
cd ~/NeoIsland && swiftc Tests/live_hover.swift -o build/live_hover && build/live_hover
```

## How the code is organised

| File | Job |
| --- | --- |
| `IslandController` | Decides when the pill is open, small or hidden; handles the mouse |
| `IslandPanel`, `IslandView`, `IslandGeometry`, `IslandModel` | The window, its drawing, its shape and its state |
| `Liquid` | The pill's liquid outline, its springs, and noticing a file dragged nearby |
| `BatteryMonitor`, `LowPowerMode`, `CountdownTimer`, `MusicController`, `MusicScripts` | The features |
| `CalendarController`, `CalendarFetcher`, `CalendarLinks`, `CalendarOpener` | Keeping calendars up to date, their links, and opening events |
| `ClassSchedule`, `ClassViews`, `ClassSettings` | Your weekly classes |
| `ICalendar`, `CalendarFeed`, `Recurrence`, `CalendarTime`, `CalendarTimeZones`, `MeetingLink`, `CalendarAgenda` | Reading calendar files and choosing what is next |
| `DictationController`, `DictationSession`, `SpeechRecognizer`, `Microphone`, `Transcript` | Dictation, from microphone to words |
| `TextInserter`, `Clipboard`, `Shortcut` | Putting the words where the cursor is, and the global shortcut |
| `ClaudeMonitor`, `ClaudeStatus`, `Resources/claude-hook.sh` | Claude Code's status |
| `FileShelf`, `ShelfDrop`, `ShelfDragSource`, `AirDrop` | The file shelf |
| `Popups`, `IslandPlan` | What matters most when several things happen at once |
| `BatteryViews`, `TimerViews`, `MusicViews`, `CalendarViews`, `DictationViews`, `ClaudeViews`, `ShelfViews` | How the features look |
| `Settings`, `SettingsWindow` | Saved choices and the Settings window |

The code avoids SwiftUI's `@State`, because in the macOS 27 SDK it needs a compiler plugin that comes only with Xcode. State lives in `ObservableObject` classes instead.

Song details come from Music's and Spotify's AppleScript interfaces. The apps also broadcast a notification when playback changes; NeoIsland uses it only as a cue to ask again. If a future version stops sending it, the pill still updates whenever you open it.

## Checklist to test by hand

**Island**
- [ ] The pill is centred, pure black, and looks right against your menu bar.
- [ ] It opens and closes smoothly, with a slight bounce and no flicker when you move slowly across its edges.
- [ ] Typing in another app carries on while you use the pill.
- [ ] It follows you to other Spaces, disappears in full screen and comes back afterwards.
- [ ] System Settings > Accessibility > Motion > Reduce Motion: the pill changes size without bouncing, and Liquid effects is greyed out in Settings.
- [ ] Drag a file slowly past the pill: the nearest edge stretches towards it and springs back. Drop one in: the pill gulps.
- [ ] Drag a file elsewhere, or select text near the pill: nothing happens.
- [ ] Flick the pointer into an edge of the small pill: it dents slightly and still opens at once.

**Battery**
- [ ] Plug in and unplug the charger: a pop-up shows for about three seconds.
- [ ] Before the setup step, click the battery: it tells you about the setup and changes nothing.
- [ ] After it, click the battery: it turns yellow, and System Settings agrees. Click again: it goes back.
- [ ] Switch Low Power Mode in System Settings with the pill open: the battery changes colour at once.

**Timer**
- [ ] Press **1m**. The countdown shows in the small pill, then it rings and Dismiss works.
- [ ] Start a timer, close the lid for a minute, open it: the time has moved on.

**Music**
- [ ] Play a song, press Connect, then Allow: title, artist and artwork appear.
- [ ] Previous, play/pause and next work, and the pill updates when you skip in the music app itself.
- [ ] Quit the music app: the pill clears and the app doesn't reopen.
- [ ] Repeat with Spotify, if you use it.

**Calendar**
- [ ] Add your calendar's secret iCal link: the next event and its countdown are right.
- [ ] Click the event: Google Calendar opens at that event, in its web app if you have one. (A web app made with Chrome can only be brought to the front.)
- [ ] Ten minutes before an event with a video call, a pop-up appears and Join opens the call.
- [ ] Turn Wi-Fi off and press Refresh Now: the events stay, and Settings says you're offline.
- [ ] An invitation you declined, and a cancelled meeting, don't show.

**Dictation**
- [ ] Click in a text field, press Control-Option-D, allow the microphone, and talk. The waveform moves and words appear.
- [ ] Press the shortcut again: the text is copied. Press Allow, switch NeoIsland on, and try again: now it goes in by itself.
- [ ] Try it in Notes, in your browser and in Terminal. Your cursor stays where it was.
- [ ] Copy something first, dictate, then press Command-V: what you copied is still there.
- [ ] Try it in a password field: nothing is typed.
- [ ] Start dictating and lock the screen: when you unlock, it has stopped.
- [ ] Escape cancels, and the orange microphone dot in the menu bar goes away when you finish.

**Claude Code** (after adding the hooks)
- [ ] Send Claude a message: the pill says Working, then Finished.
- [ ] When Claude asks for permission or asks you a question, the pill says Your turn.
- [ ] Quit NeoIsland and use Claude Code: nothing changes there.

**File shelf** (use files you don't mind losing the first time)
- [ ] Drag a file from Finder onto the pill: it opens and takes the file. The original is still in its folder.
- [ ] Drag it from the pill to the desktop: a copy appears there, and the original hasn't moved.
- [ ] Drag it from the pill to the Trash in the Dock: nothing happens to it.
- [ ] Rename the original, open the pill: the shelf has the new name.
- [ ] Press the AirDrop button: macOS's AirDrop window opens.

**Settings**
- [ ] Both sliders move the pill as you drag, and each feature switch works.
- [ ] Turn on Launch at login, then log out and back in.
- [ ] If you use an external display, plug it in and out: the pill stays on the MacBook's screen.
