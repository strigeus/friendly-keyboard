# Maintaining Friendly Keyboard

For whoever changes the project, people and AI assistants alike.

## Rules

- Someone depends on this keyboard to use their Mac. Never leave them without one that works: build and test first, then restart it, and keep a working copy at hand.
- It must feel quick. Nothing slow belongs on the main thread.
- Tests must not type into other apps, move the mouse or change the user's settings.
- Everything the user writes stays on their Mac. Dictations, learned words and trained models are never uploaded. Neither is the app made by `build.sh`, because its signature can show the developer's name; only upload the one made by `release.sh`.

## A change

1. Change the code and add a test for it, in `Sources/SelfTest.swift` or the `--lifecycle` part of `Sources/Tools.swift`.
2. Run `./check.sh`. It builds the app, runs the tests and looks for private information. Put words of your own that must never be published in `.private-words`, one per line; that file is not uploaded. The test of windows and menus only runs when nobody has used the Mac for three minutes; the script says so if it was left out, and then it should be run again later.
3. Restart the keyboard and use it for a day or so.
4. Read the whole difference (`git diff`) before uploading. The script finds known words, not everything that is private.
5. Commit with an email address that may be public, such as the private one from GitHub, and push. History stays, so a mistake cannot simply be taken back.
6. See that the checks on GitHub pass.

Keep the history straight: rebase or squash, no merge commits.

## A new version

1. Change `VERSION` in `build.sh`, commit and push, and see that the checks on GitHub pass.
2. Run `./release.sh`. It builds for Apple silicon without the developer's name, and looks for private information in the finished file.
3. Tag the same commit (`git tag -a v0.2 -m "Version 0.2"`), push the tag, and add the zip file from `build/release` to a release on GitHub.

## Before updating macOS

These parts depend on things that Apple can change without notice:

| Part | Where |
|---|---|
| Brightness, media and volume keys | `Sources/SystemControls.swift` |
| Ending trackpad drags | `Sources/Extras.swift` |
| Next words from the spell checker | `Sources/Suggestions.swift` |
| Sending keys, and the permission to do so | `Sources/Output.swift` |
| Apple's own panels | `Sources/PanelModel.swift` |

Have Apple's keyboard ready (System Settings > Accessibility > Keyboard) before the update. Afterwards run `./check.sh`, then try typing, a suggestion, volume, brightness and a trackpad drag. `--controls` tests volume and brightness without changing them.

Dictation into Windows App reads the history file of FluidVoice (`Sources/RemoteDictation.swift`), so it can break when FluidVoice is updated. The language model needs Homebrew's `mlx-lm`; if that stops working, the simpler suggestions take over.

## Changes from others

Read all of the code before running it: this app sees everything that is typed. Be wary of anything that adds a network connection, a download or a new place where text is saved. Then run `./check.sh` and try the change yourself.
