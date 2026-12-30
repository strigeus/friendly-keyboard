# Friendly Keyboard

An on-screen keyboard for Mac with smart word suggestions, for people who type with a mouse or trackpad.

![Friendly Keyboard](docs/keyboard.png)

It looks and works like the Accessibility Keyboard of macOS, with larger text, better suggestions and more keys you can choose yourself.

## What it does

- **Suggests words** from what you have written so far, in two rows, in up to 35 languages. Several languages can be on at once, and each window keeps to its own.
- **Forgives near misses:** if you hit the key next to the right one, the right word is still suggested.
- **Text size** of keys and suggestions can be changed separately.
- **A row of editing keys:** cut, copy, paste, undo, delete word and more. ••• > Settings… > Keys > Edit Keys… moves, removes and adds keys, or makes keys for your own shortcuts, using clicks only.
- **European and American key shapes**, and whatever keyboard layout is active on the Mac.
- **Panels** made in Apple's Panel Editor can be used under ••• > Settings… > Keys.

## Install

You need macOS 14 or later. If you cannot type without an on-screen keyboard, keep Apple's own keyboard open until this one works (System Settings > Accessibility > Keyboard).

### Download, for Macs with Apple silicon (M1 or later)

1. Get the zip file from [Releases](https://github.com/strigeus/friendly-keyboard/releases/latest) and unpack it.
2. Move Friendly Keyboard to Applications and open it.
3. macOS stops it the first time, because the app is not registered with Apple. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. Only do this if you trust the project; you can also build the app yourself from the code, as below.
4. Follow the Getting Started window. macOS asks you to allow the app under **System Settings > Privacy & Security > Accessibility**; without that it cannot type.

After installing a newer version, macOS may forget that permission. Then remove Friendly Keyboard from the Accessibility list and add it again. The version you have is shown at the top of Settings.

### Build it yourself

This works on Intel Macs too. You need Xcode or its command line tools. Get those by running `xcode-select --install` in Terminal.

1. Download this project (Code > Download ZIP) and unpack it.
2. In Terminal, go to the folder and run `./build.sh`.
3. Move `build/Friendly Keyboard.app` to Applications and open it.
4. Follow the Getting Started window and allow the app to type, as above.

After building again, macOS may forget the permission unless you have a signing certificate in Xcode. Then remove Friendly Keyboard from the Accessibility list and add it again.

It has been used daily on one Mac with Apple silicon and a Swedish keyboard. The automatic checks also build and test it on Intel and on macOS 15 and 26, but nobody has used it there yet, or on an American keyboard. Please report what you find.

## Using it

- **Move** it with the four-arrow handle in the upper left corner. The ••• button has the most used choices, and Settings… there has all of them.
- **Function keys** appear while fn is on. A second click on fn shows brightness, media and volume. They can always be shown under ••• > Settings… > Keys.
- **A suggestion adds a space**, so you can click the next one at once. ↶ takes the last suggestion back.
- **The menu** opens with ••• or a right-click anywhere on the keyboard. **Minimize** is at the top.
- **Minimized keyboard:** point at the small, faint bar to open it. The bar disappears while the mouse is still, so it is out of the way during a film, and comes back when the mouse moves.
- **Auto-Hide** in the ••• menu minimizes the keyboard a few seconds after the mouse has left it. Choose how many under ••• > Settings… > General.
- **Hide when scrolling**, in the same place, minimizes it when you scroll with two fingers on the trackpad.
- **Hide Keyboard** leaves it running in the background. **Quit** stops it, and the Mac extras with it.
- **Hidden keyboard:** press ⌃⌥K, click the keyboard icon that appears in the menu bar, rest the mouse in the top left corner of the screen for a second, or open the app again. You can also choose a trackpad gesture, such as a tap with four fingers. The gesture and the hotkey are under ••• > Settings… > General.

## Privacy

Everything stays on your Mac; the app itself makes no network connections.

- Learning is on from the start and can be turned off in Getting Started or Settings. Learned words are kept in `~/Library/Application Support/Friendly Keyboard/learned.json`.
- Nothing is recorded in password fields.
- FluidVoice's history is only read if you turn on typing dictations into Windows App.

## Extras

All of these start turned off, except the clipboard key. They are under ••• > Settings…, on the pages Mac Extras and Windows App.

- **End Trackpad Drags at Once:** no delay when the fingers lift after a drag.
- **Move Files in Finder with ⌘X and ⌘V.**
- **Type FluidVoice Dictations into Windows App:** FluidVoice cannot insert text into a remote desktop, so the keyboard types it. The remote PC should use the same keyboard layout as the Mac.
- **Clipboard Key in Windows App:** a key that types the text copied on the Mac into the remote PC. It only appears while Windows App is in front.

## Suggestions and language models

Suggestions come from the spell checker of macOS, small word lists for English and Swedish, and what the keyboard learns from you. Other languages have no word list yet, and macOS may need a while to fetch its own words the first time a language is used; contributions to `Sources/WordData.swift` are welcome.

For better suggestions, the keyboard can use a language model that runs on your Mac. This is for technical users so far: it needs Apple silicon, Homebrew's `mlx-lm`, and a Gemma model in MLX format in `~/Library/Application Support/Friendly Keyboard/model`. No model is included.

The scripts in `Model` train one on your FluidVoice dictations: `prepare.py` (leaves out texts that mention passwords, email addresses or long numbers), `prepare_model.py`, `mlx_lm lora -c lora.yaml`, `build_model.py`, then `calibrate.py` and `evaluate.py` to measure it. **Never share a model trained on your own text: it can repeat what you wrote.**

## For developers

| File | Purpose |
|---|---|
| `Sources/KeyboardView.swift` | drawing, layout and mouse handling |
| `Sources/Controller.swift` | window, menus, typing logic |
| `Sources/Suggestions.swift`, `BackgroundEngine.swift` | ranking, languages and learning, on their own thread |
| `Sources/LanguageModel.swift`, `Model/predict.py` | the optional language model |
| `Sources/PanelModel.swift`, `RowEditor.swift` | layouts, Apple's panel files, the row of editing keys |
| `Sources/Output.swift` | sends keys, sticky modifiers |
| `Sources/Extras.swift`, `RemoteDictation.swift` | the extras |

`./check.sh` builds the app and runs the tests. [MAINTAINING.md](MAINTAINING.md) tells how to make and upload a change safely.

Single checks, run with the program in `build/Friendly Keyboard.app/Contents/MacOS`; none of them types into other apps: `--selftest`, `--lifecycle` (shows the keyboard briefly), `--stress`, `--perf`, `--suggest "Can you he"`, `--snapshot out.png --two --compact`.

The app uses a private part of macOS for the trackpad extra, so it cannot be in the App Store.

## License

Copyright (C) 2026 Friendly Keyboard contributors

Friendly Keyboard is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either [version 3](LICENSE) of the License, or (at your option) any later version. It comes without any warranty.

See [CREDITS.md](CREDITS.md) for the work it builds on, which has its own license.
