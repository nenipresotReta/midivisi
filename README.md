# Midivisi

Control your Mac from a MIDI keyboard while it keeps playing into your DAW.

![Midivisi settings window](docs/screenshot-light.png)

## Three modes

| Mode | Bound controls | Everything else |
|---|---|---|
| **Play** | go to the DAW untouched | DAW |
| **Hybrid** | control the Mac, never reach the DAW | DAW |
| **Control** | control the Mac | dropped |

Switch modes from the menu bar, the settings window, or a *toggle chord*: any chord you never play, recorded in settings. It cycles Play → Hybrid → Control.

## What you can bind

- **Media keys**: play/pause, next, previous, volume, mute, brightness
- **Keyboard shortcuts**, recorded by pressing them
- **Shell commands**, **Shortcuts** (the app), **open an app**
- **System volume** on a fader or knob (0–127 → 0–100%)
- **Display brightness** on a fader, one fader per display. Uses [BetterDisplay](https://github.com/waydabber/BetterDisplay) when it is running, otherwise DDC/CI directly on Apple Silicon.
- **Sleep displays from a fader**: give brightness faders a threshold. When every armed fader is below it, the displays sleep while the Mac keeps running; push any fader back up and they wake.
- **Display sleep / wake** on a single key

To bind, pick a function and move the control.

The settings window also shows the keys you hold on a grand staff, with the chord name and the role of each note.

Interface in English and Chinese; follows the system language unless set in settings.

## Requirements

- macOS 14 or later
- Xcode or the Command Line Tools (Swift 5.9+)
- Apple Silicon for direct DDC brightness; with BetterDisplay running, brightness works on any Mac it supports
- Any class-compliant MIDI keyboard or controller

## Build and install

```sh
git clone https://github.com/nenipresotReta/midivisi.git
cd midivisi
./build.sh --install
```

`./build.sh` alone builds `build/Midivisi.app` without installing.

### Permissions

Midivisi posts media keys and keyboard shortcuts, so it needs **Accessibility** access (System Settings → Privacy & Security → Accessibility). It asks on first launch.

macOS ties that permission to the app's code signature. An ad-hoc signed build gets a new signature every time you rebuild, so the permission is lost after each build. To keep it, sign with a stable self-signed certificate:

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name it, for example, `Midivisi Signing`; Identity Type: *Self-Signed Root*; Certificate Type: *Code Signing*.
3. Put the name in a file called `signing.local` next to `build.sh` (it is git-ignored), or set `SIGN_IDENTITY`.

Grant Accessibility once more after the first signed build; later rebuilds keep it.

## Using it with a DAW

Midivisi creates a virtual MIDI source called **Midivisi**. In your DAW's MIDI input settings, enable **Midivisi** and disable your keyboard's own input — otherwise the DAW receives everything twice and bound controls leak through.

In Play mode everything is forwarded unchanged, with under 0.1 ms added latency.

If you route MIDI through virtual ports (IAC Driver or similar), choose your keyboard in the settings instead of *All devices*, so Midivisi never listens to a port your DAW sends back out on.

## Configuration

`~/Library/Application Support/Midivisi/config.json`, saved as you edit.

## Security

Shell command bindings run as you, with Midivisi's permissions, including Accessibility. Anything that can edit `config.json` can therefore make a key on your MIDI keyboard run a command. Only bind commands you trust, and treat the config file like a script.

## Development

The code is four files in `Sources/`:

- `Engine.swift`: configuration, MIDI input, routing and actions
- `UI.swift`: settings window and menu bar
- `Staff.swift`: note spelling, chord names and the grand staff
- `DDC.swift`: DDC/CI brightness over `IOAVService`

Launch flags useful when working on the interface:

```sh
open build/Midivisi.app --args --settings          # open the settings window at launch
open build/Midivisi.app --args --dark --snapshot /tmp/shot.png   # render the window to a PNG
open build/Midivisi.app --args --lang zh --settings              # preview a language without saving it
```

## License

MIT
