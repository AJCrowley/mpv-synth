<p align="center">
  <img src="docs/images/app-icon.png" alt="mpv-synth" width="120">
</p>

<h1 align="center">mpv-synth</h1>
<p align="center"><b>A media player for Windows built for how people actually watch things.</b></p>
<p align="center"><b>Full support for 21 languages, experience a player without guessing at what menus mean.</b></p>
<p align="center"><b>NB: New GUI cannot be obtained by cloning repo, it must be downloaded from the <a href="https://github.com/AJCrowley/mpv-synth/releases/latest/">releases tab</a>.</b></p>
<p align="center">
  <a href="https://mpvsynth.app">Website</a> ·
  <a href="https://www.reddit.com/r/mpvsynth/">r/mpvsynth</a> .
  <a href="https://github.com/AJCrowley/mpv-synth/releases/latest">Download</a> ·
  <a href="manual.pdf">User manual (PDF)</a> ·
  <a href="https://github.com/AJCrowley/mpv-synth/issues">Report a problem</a>
</p>

![mpv-synth playing a video with the filmstrip timeline, chapters and a hover preview](https://mpvsynth.app/screenshot.png)

When I switched back to Windows after years on macOS, I was shocked at how bad the media player situation is. I wanted a modern, fast, and flexible player that just works, that played the next episode when watching a series without having to mess around with useless windows and open files manually. All that I could find were media players built out of Windows 2000 forms components that looked like they belonged in a museum. Windows that sat around after they had finished doing anything, ugly GUI, and DolbyVision HDR content that rendered in a green and purple hue that many of you will be familiar with.

mpv-synth is a Windows media player built on [mpv](https://github.com/mpv-player/mpv), with frame interpolation, automatic HDR colour management, a filmstrip timeline, OpenSubtitles integration and one-click browser streaming. A small companion app installs it, keeps it up to date and lets you change every setting without ever opening a text file.

It is free, with no premium tier, no ads and no feature gates.

---

## Contents

- [Why mpv-synth](#why-mpv-synth)
- [Features](#features)
- [Quick start](#quick-start)
- [The mpv-synth app](#the-mpv-synth-app)
- [Using the player](#using-the-player)
- [Configuration files](#configuration-files)
- [Updating, backups and moving to a new PC](#updating-backups-and-moving-to-a-new-pc)
- [Script-based install](#script-based-install)
- [Browser extensions](#browser-extensions)
- [Troubleshooting](#troubleshooting)
- [Uninstalling](#uninstalling)
- [Acknowledgements](#acknowledgements)
- [Support](#support)

---

## Why mpv-synth

Windows has never had a great media player. The popular ones work, but many feel like they were designed decades ago: clunky interfaces, windows left on your desktop after playback ends, no memory of where you were in a file, no idea that you might want the next episode.

Compare that to your phone. You open a file and it plays. When it's done, it's done. mpv-synth brings that experience to Windows: open a video and it plays, with no splash screen and no library to build. When there is nothing left to watch in the folder, the player closes.

mpv is one of the most capable media engines there is, and it has always had a reputation for needing text files and scripts to set up. mpv-synth keeps the power and removes the intimidation.

---

## Features

| | |
|---|---|
| **Frame interpolation** | A full VapourSynth pipeline. Match your display's refresh rate, stick to 60 fps, or push 240. Switch it on automatically by video resolution, or pick a frame rate per file from the right-click menu. |
| **Automatic colour management** | `icc-detect` reads the colour space and HDR metadata of every file. HDR passes through on capable displays and is tone-mapped correctly on SDR ones. No more green and purple Dolby Vision files. |
| **Night mode audio** | One key (`n`) evens out loud and quiet sound, so dialogue stays clear without explosions or music filling the room. The right-click menu shows a tick while it is on. |
| **Filmstrip timeline** | Up to 150 thumbnails composited into the seek bar, so you can see where the scenes are. Hover for a frame-accurate preview. |
| **Auto-advance and resume** | When a video ends, the next file in the folder starts. Quit mid-file and it resumes where you stopped. |
| **OpenSubtitles integration** | Search and download subtitles from the right-click menu, or let the player fetch them automatically when a video has none in your language. |
| **Simplified controls** | A minimal control box that blurs the video behind it like frosted glass, with configurable skip buttons, a timeline in your Windows accent colour, chapter marks, and dark and light modes. |
| **Dynamic right-click menu** | A native Windows menu generated from your key bindings. Add a shortcut and it appears in the menu. |
| **Installer, updater and settings app** | One app installs everything, keeps it current and edits every setting with the right kind of control for each one. |
| **21 interface languages** | The app and the player's right-click menu are available in English plus 20 other languages. |

---

## Quick start

1. Download the app zip from the [latest release](https://github.com/AJCrowley/mpv-synth/releases/latest) and extract it anywhere.
2. Run **mpv-synth.exe** and accept the Windows administrator prompt.
3. Choose your options and press **Install**.
4. Double-click a video.

That is the whole setup. The app downloads and installs everything the player needs.

> If Windows SmartScreen warns about an unrecognised app, choose **More info**, then **Run anyway**.

**Requirements:** Windows 10 or 11 (64-bit) and an internet connection for the install. The app uses the Microsoft Edge WebView2 runtime and installs it for you if it is missing.

---

## The mpv-synth app

The app has four tabs. Everything it does is also possible by editing the config files by hand, so nothing is locked away.

### Install

On a PC without mpv-synth, the first tab is a guided install.

![The install screen](docs/images/app-install-dark.png)

- **Player build.** The app checks your processor and recommends the faster `mpv-v3` build if it supports it, or the standard build if not.
- **Picture mode.** *Quality* uses the high-quality renderer and suits most PCs. *Performance* uses a lighter renderer with simpler scaling and zero-copy hardware decoding, to help older PCs and integrated graphics cope with demanding video such as 4K. The app recommends one based on your graphics and the overall power of the PC. You can change it later.
- **Language.** Sets your audio and subtitle language, and switches the app to that language if a translation is available.
- **Subtitles.** Show none, forced subtitles only, or always show subtitles in your language. You can also turn on automatic subtitle download.
- **Smooth motion.** Choose whether frame interpolation is on by default, the target frame rate (or "native" to match your display) and the largest video size to apply it to. The suggestion is deliberately cautious: interpolation is demanding.
- **Shortcuts and file types.** Add the app to the Start Menu or desktop, and make mpv-synth the player for your media files.
- **Install folder.** `C:\Program Files\mpv-synth` by default. The app copies itself there, so the Start Menu and desktop shortcuts always open it.

When the install finishes, an optional guide helps you set up the browser extension.

### Update

Once installed, the first tab becomes the update screen.

![The update screen](docs/images/app-update-dark.png)

It lists every component, the version you have and the newest available: the app itself, the mpv-synth scripts and settings, mpv, yt-dlp, ffmpeg, Deno, the portable Python, VapourSynth, open-svpflow and subliminal. Python is installed by default because VapourSynth, subtitle downloads (subliminal) and the browser extension depend on it, and it updates on its own row. The optional browser extension is at the bottom of the list, with an **Install** button if you don't have it yet and an **Update** button when a newer version is available. Press **Update** on one row, or **Update all** (which never installs the extension on its own). Press **Check again** to refresh the list.

- The mpv-synth scripts and settings are versioned by the latest commit on this repository, so you get fixes as soon as they are published.
- If you have changed a setting that an update also changes, the app asks what to do. See [Updating, backups and moving to a new PC](#updating-backups-and-moving-to-a-new-pc).
- Each time it opens, the app also checks that subtitle downloads (subliminal) will work in the player, and repairs them if they won't.
- **Export config** and **Import config** are at the top, and **Uninstall** is at the bottom.
- If the install was already there when the app first ran (for example when moving over from the script-based install), the app offers a one-time prompt to create the Start Menu and desktop shortcuts and file associations.

### Menu & Shortcuts

![Menu and Shortcuts](docs/images/app-shortcuts-dark.png)

Every keyboard and mouse binding, with its action and its place in the right-click menu. Search the list, or filter it to *In menu* or *Not in menu*. Choose **Edit** on a row, or **Add shortcut**, and:

- click the key box and press the keys you want, or choose a mouse button or wheel direction from the list;
- type an action, with suggestions for common ones;
- set where it appears in the right-click menu with a path such as `Tools > Toggle Border`, or leave the path empty to keep it out of the menu.

<img src="docs/images/app-shortcut-edit-dark.png" alt="Editing a shortcut" width="640">

**Revert to defaults** restores the shortcuts and menu that come with mpv-synth. A copy of your file is kept first.

> mpv writes Shift plus a letter as a capital letter, so Ctrl+Shift+K is stored as `Ctrl+K`. The editor shows the keys the way you pressed them.

### mpv-synth (player settings)

![Player settings](docs/images/app-player-subtitles-dark.png)

Every mpv setting in one place, with a plain-language explanation and the right control for each one: switches for on/off, drop-downs for fixed choices, number boxes with the allowed range, tag boxes for lists, and a colour picker with an opacity slider for colours. Settings are grouped by the same headings as the official mpv manual.

- **Basic, Advanced and Expert** controls how much you see. Basic has the settings most people want. Expert adds the full list of options your version of mpv supports, and lets you add any of them by name.
- **Search** looks across all of them.
- A **Quality / Performance** switch at the top changes the picture mode at any time.
- Changes are checked before they are saved, so a value mpv would reject can't be written. Each changed setting has a button to return it to the default.
- Press **Save** and the changes apply the next time the player starts.

### Plugins

![Plugin settings](docs/images/app-plugins-light.png)

One page for every plugin's settings: Autoload, Filmstrip, ICC Detect, Night mode audio, OpenSubs, Playback speed steps, Recently played, the right-click menu, Simplified OSC, Thumbfast, uosc and VapourSynth. The same Basic, Advanced and Expert levels apply, settings that depend on another setting are greyed out until it is switched on, and lists of values are edited as tags.

### Light and dark

The app follows your Windows theme, or you can choose light or dark with the buttons at the top. The globe button changes the language.

<p>
<img src="docs/images/app-install-light.png" alt="The install screen in light mode" width="49%">
<img src="docs/images/app-update-light.png" alt="The update screen in light mode" width="49%">
</p>

---

## Using the player

All actions are in the right-click menu, with their keyboard shortcuts shown alongside. These are the ones you'll use most.

![The right-click menu](https://mpvsynth.app/screenshot-menu.png)

| Key | Action |
|---|---|
| `Escape` | Toggle fullscreen |
| `Space` | Play / pause |
| `q` | Quit and remember the position |
| `←` / `→` | Seek 5 seconds. Hold `Ctrl` for 5 minutes |
| `↑` / `↓` | Seek 30 seconds forward / back |
| `a` / `d` | Previous / next chapter |
| `w` / `s` | Step one frame forward / back |
| `,` / `.` | Previous / next file in the folder |
| `[` / `]` | Playback speed down / up through your list of speeds |
| `\` | Reset playback speed |
| `-` / `=` | Volume down / up |
| `m` | Mute |
| `n` | Night mode: even out loud and quiet sound |
| `v` | Show or hide subtitles |
| `Ctrl+v` | Cycle subtitle tracks |
| `Shift+s` | Browse OpenSubtitles |
| `Alt+t` | Download the best-matching subtitles |
| `Alt+s` | Manual OpenSubtitles search |
| `Ctrl+i` | Toggle automatic ICC profile detection |
| ``Alt+` `` | Smooth motion off |
| `Alt+1` | Smooth motion at the display's native rate |
| `Alt+2` to `Alt+5` | Smooth motion at 60, 120, 144, and 240 fps |
| `1` / `2` / `3` / `4` | Raise contrast / brightness / gamma / saturation. Hold `Shift` to lower it |
| `p` / `Shift+p` | Screenshot / screenshot without subtitles |
| `e` | Show the current file in Explorer |
| `t` | Show the statistics overlay |
| `Ctrl+f` | Open the config folder |
| `U` | Open the app at the Update tab |
| `I` | Open the app at Menu & Shortcuts |
| `E` | Open the app at the mpv-synth settings |
| `Ctrl+e` | Open the app at Plugins |

Key names are case-sensitive: `U` means Shift+u.

### On-screen controls

![Timeline and controls](https://mpvsynth.app/screenshot-timeline.png)

Move the mouse to show the control box: previous and next file, skip back and forward, play/pause and the timeline. The small diamonds under the timeline mark the chapters. Hover over the timeline to see the time at that point, click to jump there, or right-click to jump to the nearest chapter.

Change how it looks in **Plugins → Simplified OSC**:

- **Blur behind the box** blurs the video behind the controls. Change its strength, or turn it off if playback stutters while the controls are showing. It needs the *Quality* picture mode; in *Performance* mode the box is see-through without the blur.
- **Box transparency** and **Button transparency** set how much of the video shows through.
- The **Timeline** section sets the height and colours of the bar, the look of the knob and the distance to the chapter marks. The part already played uses your Windows accent colour, or a colour you choose.

### Subtitles

Your language is set during install and can be changed in the **mpv-synth** tab (`alang` for audio, `slang` for subtitles). With the default settings, a video in your language shows only forced subtitles (the ones for foreign-language parts), and a video in another language shows full subtitles in yours. The `subs-with-matching-audio` and `subs-fallback-forced` settings control this.

**Subtitle size**, **Subtitle scale** and **Subtitle colour** (with an opacity slider) are in the Subtitles section of the same tab, at the Basic level. While a video is playing, `f` and `F` make subtitles smaller and larger.

The OpenSubs plugin can fetch subtitles from online providers. Turn on automatic download in the install screen or the Plugins tab, or use the Subtitle menu to browse and pick from a list.

### Smooth motion

![Statistics overlay showing interpolation at 240 fps](https://mpvsynth.app/screenshot-stats.png)

Frame interpolation creates in-between frames so motion looks smoother. Choose a frame rate from the VapourSynth menu or with `Alt+1` to `Alt+5`, or set up automatic rules in the VapourSynth plugin settings: for example, 60 fps for videos up to 1080p and 30 fps for videos up to 4K. It needs a reasonably powerful PC. If playback stutters, lower the frame rate, lower the resolution limit, or turn it off.

### Night mode

Press `n` (or choose **Audio → Night mode (even out volume)** in the right-click menu) to even out the sound: quiet speech is brought up and sudden loud passages are held back, so you can watch late without turning the volume up and down. The menu entry has a tick while night mode is on, and a short message appears on screen when you switch it. It is off at the start of each session unless you choose otherwise in **Plugins → Night mode audio**, where you can also tune how strongly it works (the analysis window, smoothing, target peak and maximum boost) or turn the feature off.

### Watching online video

![Playing a YouTube video](screenshot-web.png)

Open a link from YouTube, Twitch and many other sites and mpv-synth plays it through yt-dlp. The optional [browser extensions](#browser-extensions) add a "Play in mpv-synth" option to web pages.

---

## Configuration files

You never have to touch these, but they are plain text and always available. The app edits them for you.

| File | What it holds |
|---|---|
| `portable_config\mpv.conf` | The main player settings |
| `portable_config\input.conf` | Keyboard and mouse bindings, and the right-click menu. The app installs the version written in its own language (kept in the repository as `input.en.conf`, `input.fr.conf` and so on) |
| `portable_config\script-opts\*.conf` | One file per plugin, each setting described in a comment above it |
| `portable_config\script-opts\backups\` | Copies of plugin settings made before the app overwrote them |
| `mpv-synth-app.json` | The app's own record of what is installed |

In the plugin files, a setting with `#` in front is at its default value. Remove the `#` to override it. Settings in `mpv.conf` work the same way as in any mpv install.

An `input.conf` line looks like this:

```
[key]    [action]    #menu: Top Level > Submenu > Item name
```

The `#menu:` part is optional. Use `_` as the key for a menu entry that has no shortcut, and `>` for each submenu level.

---

## Updating, backups and moving to a new PC

**Your settings are never overwritten without asking.** When an update changes a setting that you have also changed, the app shows both values side by side.

![The update merge dialog](docs/images/app-merge-dark.png)

Choose *Keep mine* or *Use new* for each setting, for a whole plugin at once, or for the whole update with the two buttons at the top. Nothing is written until you press **Apply update**, and **Cancel** changes nothing.

- Settings you haven't changed simply take the new defaults.
- Scripts and other non-settings files are always updated to the new version.
- Before a settings file is replaced, a copy is kept as `.bak`. Plugin settings backups go in `script-opts\backups`; `mpv.conf.bak` and `input.conf.bak` sit next to the originals.
- The first update after moving over from the script-based install lists every setting that differs from the new defaults, because there is no record yet of what the previous defaults were. Use **Keep all my settings** to skip past it.

**Export config** saves every `.conf` file to a single zip. **Import config** unpacks a zip over the installed settings, keeping a backup of each file it replaces. Use them to move your setup to another PC or to keep a safe copy.

The app can also update everything silently: run `mpv-synth.exe --auto` and it updates all components, keeps your settings, and closes.

---

## Script-based install

The app is the recommended way to install and the only one that updates mpv-synth itself. The scripts are there for people who prefer to install straight from the source download: they install everything the player needs and can keep that software current.

1. Download **Source code (zip)** from the [latest release](https://github.com/AJCrowley/mpv-synth/releases/latest) and extract the whole zip where you want the install to live (`C:\Program Files\mpv-synth` is recommended). Don't run `INSTALL.BAT` from inside the zip.
2. Run `INSTALL.BAT` and accept the administrator prompt. It downloads mpv, ffmpeg, yt-dlp, Deno, VapourSynth (with its own portable Python), SVPflow and subliminal, registers file associations and creates the Start Menu and AutoPlay entries. It asks no questions, and deletes itself once everything is installed. If a download fails it stays, so you can run it again.
3. Edit `portable_config\mpv.conf` to set your language (`alang`, `slang`) and any other settings.
4. Run `updater.bat` (or press `U` in the player) at any time to update mpv and that support software. It doesn't change mpv-synth's own scripts and settings; to update those, use the app.

If the window closes before you can read it, the log of the last run is saved to `%TEMP%\mpv-synth-updater.log`. If you later switch to the app, run it in the same folder: it recognises the existing install and offers to finish setting up shortcuts.

---

## Browser extensions

The extensions are optional. mpv-synth works as a local player without them. They add a "Play in mpv-synth" option to any page with embedded video, in Chrome-family browsers and Firefox.

1. Open the app, go to the **Update** tab and press **Install** on the **Browser extension** row (or choose **Set up browser extension** at the end of the install). Pick your browser and the app downloads the extension and registers the helper that lets the browser start the player. You don't need to run `install.bat`. (To do it by hand instead, extract `installer\mpv-synth-extension.zip` and run `native\install.bat` as administrator.)
2. **Chrome, Edge, Brave, Vivaldi:** go to `chrome://extensions`, turn on Developer mode, choose **Load unpacked** and select the `extension\chrome` folder in your install folder. **Firefox:** go to `about:debugging#/runtime/this-firefox`, choose **Load Temporary Add-on** and select `manifest.json` in the `extension\firefox` folder.
3. Click the mpv-synth icon in the toolbar and check that the mpv location (the folder holding `mpv.exe`) and config location are right. If you installed to the default folder, the pre-filled values are correct.

**Updating.** When a newer extension is available the Update tab shows **Update** on its row, including for an extension you installed earlier or with the script install. The app replaces the files where they are, so afterwards you only need to reload the extension: press the reload button on its card in `chrome://extensions`, or load the temporary add-on again in Firefox.

**The browser says "Error when communicating with the native messaging host".** The helper is a small program, `extension\native\mpv-synth-host.exe`, that the app installs and registers for you, so nothing else needs installing. If the error appears, press **Update** on the extension row to reinstall it, then run `mpv-synth-host.exe --selftest` in a command prompt to confirm it starts. Its log is `%LOCALAPPDATA%\mpv-synth\mpv_synth_host.log`. (A script install without the app uses a Python helper instead, which runs on the portable Python that comes with VapourSynth.)

---

## Troubleshooting

**The app doesn't open, or says the WebView2 runtime is missing.** The app installs it automatically. If that fails (for example with no internet connection), install the [Microsoft Edge WebView2 Runtime](https://go.microsoft.com/fwlink/p/?LinkId=2124703) and start the app again. Windows Sandbox may not be able to run it at all.

**Playback stutters, especially at 4K.** Open the **mpv-synth** tab and switch the picture mode to **Performance**. Check that hardware decoding is on (`hwdec`), and turn smooth motion off for large videos. Press `t` while playing and look for `d3d11va` next to the decoder to confirm hardware decoding is working.

**Smooth motion does nothing, or the player reports a VapourSynth error.** Open the Update tab. If VapourSynth shows an update, apply it: that also installs the Microsoft Visual C++ runtime it needs on a clean Windows install.

**Subtitle downloads don't work.** Close the player and open the app. It checks that the subtitle downloader (subliminal) can start, and repairs it if it can't. If it still needs attention, the **subliminal** row on the Update tab shows an update: press **Update**.

**The update tab says it couldn't check for updates.** Press **Check again**. If you are offline, reconnect and retry.

**Windows Security quarantined mpv-synth or reported it as a threat.** The app installs software, registers file types and updates itself, which can look suspicious to antivirus programs, so occasional false alarms happen. In Windows Security open **Virus & threat protection → Protection history**, choose the item and then **Actions → Restore** (and **Allow on device** if it appears), then run the app again. You can also report it as a false positive at https://www.microsoft.com/wdsi/filesubmission, which helps clear it for everyone. Everything the app downloads comes from the projects' own release pages.

**The installer asks for administrator permission and nothing happens.** The install writes to Program Files and registers the player with Windows, so it needs the permission. Accept the prompt. If you declined it, run the app again.

**File types open in another player.** Windows keeps the final say on default apps. Open **Settings → Apps → Default apps**, find the file type and choose mpv-synth.

**Something else.** [Open an issue](https://github.com/AJCrowley/mpv-synth/issues) and say what happened and what Windows version you use.

---

## Uninstalling

At the bottom of the Update tab, **Uninstall** removes mpv, everything the app installed, your settings and the Windows registration (file types, shortcuts, environment entries). You are asked to confirm first, and your videos are never touched. Export your config first if you want to keep your settings.

---

## Acknowledgements

mpv-synth is built on the work of many talented people. Several plugins were written from scratch for this project, and others come from open source projects, some modified for reliability.

**Core**
- [mpv](https://github.com/mpv-player/mpv): the player at the core of everything.
- [mpv-hero](https://github.com/stax76/mpv-hero/): the starting point and inspiration.

**Written for mpv-synth**
- **opensubs**: OpenSubtitles search and download from the player, with several providers.
- **filmstrip**: the filmstrip timeline.
- **icc-detect**: ICC profile and HDR detection, with HDR-to-SDR tone mapping.
- **osc-simplified**: the minimal on-screen control bar.
- **vapoursynth**: frame interpolation management, frame-rate presets and automatic rules.
- **open-file-dialog**: the native Windows open dialogs.
- **the mpv-synth app**: installer, updater and settings editor.

**Modified from open source**
- [dyn_menu](https://github.com/tsl0922/mpv-menu-plugin): the right-click menu generated from `input.conf`.
- [thumbfast](https://github.com/po5/thumbfast): timeline hover previews, with a stall watchdog, filmstrip integration and process priority control.

**Bundled**
- [VapourSynth](https://github.com/vapoursynth/vapoursynth) and [open-svpflow](https://github.com/Z1xus/open-svpflow): the interpolation engine.
- [uosc](https://github.com/tomasklaen/uosc): the interface layer.
- [recent-menu](https://github.com/natural-harmonia-gropius/recent-menu): the recently played list.
- [yt-dlp](https://github.com/yt-dlp/yt-dlp), [ffmpeg](https://ffmpeg.org/), [Deno](https://deno.com/) and [subliminal](https://github.com/Diaoul/subliminal).

---

## Support

mpv-synth is free and always will be: no premium tier, no feature gates, no ads. The code is on GitHub for anyone to read, fork or contribute to.

If it has been useful, that is enough, and I am grateful to everyone who gives it a try. If you'd like to see it grow faster, with more plugins, better documentation and more languages, a coffee helps.

☕ **[Support development](https://buymeacoffee.com/ajcrowley)**

Found a problem? [Open an issue on GitHub](https://github.com/AJCrowley/mpv-synth/issues).
