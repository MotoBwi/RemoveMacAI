<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screens/overview-dark.webp">
    <img src="docs/screens/app-light.webp" alt="The RemoveMacAI app" width="840">
  </picture>
</p>


# RemoveMacAI

[![CI](https://github.com/MotoBwi/RemoveMacAI/actions/workflows/ci.yml/badge.svg)](https://github.com/MotoBwi/RemoveMacAI/actions/workflows/ci.yml)

Turn off Apple Intelligence and delete its models. The app starts with just that. If you want to debloat further, it can also stop the analytics and ads, quiet the pop-ups, switch off other apps' background updaters and get disk space back. You see every change before it happens, and every change can be undone.

<p align="center">
  <a href="https://github.com/MotoBwi/RemoveMacAI/releases/latest"><img src="docs/download.svg" alt="Download for Mac" width="236" height="56"></a>
</p>

<p align="center">
  <a href="https://motobwi.github.io/RemoveMacAI/">motobwi.github.io/RemoveMacAI</a>
</p>

Built on [pared](https://github.com/4evy/pared) by 4evy, who did the hard work first: mapping Apple's asset service, the model sets and the settings keys the Apple Intelligence part relies on.

[The Verge](https://www.theverge.com/ai-artificial-intelligence/1004672/mac-delete-apple-intelligence-ai-tool), [Ars Technica](https://arstechnica.com/apple/2026/10/command-line-tool-quickly-removes-apple-intelligence-from-macos-27/), [The Register](https://www.theregister.com/ai-and-ml/2026/10/05/get-rid-of-apples-ai-bloatware-and-reclaim-12-gb-of-storage-with-this-open-source-tool/5301213), [MacRumors](https://www.macrumors.com/2026/10/05/apple-intelligence-removal-tool-frees-mac-storage/), [AppleInsider](https://appleinsider.com/articles/26/10/05/dumb-down-your-mac-save-12gb-by-removing-apple-intelligence) and [Help Net Security](https://www.helpnetsecurity.com/2026/10/05/removemacai-turn-off-apple-intelligence/) have written about RemoveMacAI, and [Daring Fireball](https://daringfireball.net/linked/2026/10/06/cli-tool-removes-apple-intelligence-from-macos-27) linked to it.

RemoveMacAI is free. Every feature works without a license key, an account or a payment.

## Everything is free

The features that used to be paid Pro are part of the free app. Turn them on from the Pro page in the app, or from the command line. You don't need a license key, and the app never contacts a payment service.

- After a macOS update, it puts back the settings the update reset.
- Every Sunday, it moves files that rebuild themselves to the Trash.
- It stops the personal knowledge graph and checks it at every login.

```
removemacai pro watch on
removemacai pro clean on
```

## Install

### The app

1. Download `RemoveMacAI-<version>.dmg` from the [latest release](https://github.com/MotoBwi/RemoveMacAI/releases/latest).
2. Open the DMG and drag RemoveMacAI to Applications.
3. Open RemoveMacAI from Applications.

The app is signed with a Developer ID and notarized by Apple, so macOS opens it without a warning.

### Homebrew

```sh
brew install --cask motobwi/tap/removemacai
```

This installs the app in Applications and the `removemacai` command. If Homebrew says the tap isn't trusted, run `brew trust motobwi/tap` and try again. Before `brew uninstall --cask removemacai`, run `removemacai revert` to undo the changes RemoveMacAI made.

### The command line

Open the app and choose RemoveMacAI > Install Command Line Tool… to get the `removemacai` command. The app and the command line are the same program and share the same undo history.

## What it does

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screens/privacy-dark.webp">
    <img src="docs/screens/settings-light.webp" alt="Privacy settings in RemoveMacAI" width="840">
  </picture>
</p>

The app opens on Apple Intelligence alone. **Show More Tools** in the sidebar brings in the rest.

| Section | What you can turn off or change |
|---|---|
| Apple Intelligence | Siri, Writing Tools, Genmoji, Image Playground, ChatGPT, summaries in Mail, Messages, Safari, Notes and notifications, inline predictions, Spatial Photos, Photos Clean Up, Xcode predictive completion. The models are deleted and blocked from downloading again. Keep any feature you use. |
| Privacy | Mac Analytics, personalized ads, Improve Siri and Dictation, Improve Search, Spotlight internet results, Look Up suggestions, Safari search suggestions, Game Center, the personal knowledge graph |
| Annoyances | Clicking the wallpaper hiding every window, desktop widgets, the media keys, all Music launches (including AirPods; opt-in), iPhone Mirroring |
| Apple apps | Apple Music in the Music app, the Book Store, unused Apple apps in the Dock |
| Finder | File extensions, hidden files, the path and status bars, folders first, searching the current folder, the extension warning, `.DS_Store` files on network drives, emptying the Trash after 30 days, saving to your Mac instead of iCloud, the Library folder |
| Dock and windows | Recent apps, the auto-hide delay, bouncing icons, minimizing into the app icon, window animations, gaps between tiled windows, screenshot shadows |
| Typing | Autocorrect, smart quotes and dashes, the double-space period, automatic capitals, the accent menu on held keys |
| Background items | Updaters and helpers other apps install, such as Google's updater, shown with what they run and switched off one by one |
| App Permissions | Which apps may use the camera, microphone, screen recording, Full Disk Access, Accessibility, Input Monitoring, Automation, your files, contacts, calendars, photos and more. Flags permissions left behind by apps that are gone, and takes one back so the app has to ask again. |
| Duplicates | Finds exact duplicate files in your home folder by size and SHA-256 hash, keeps one copy in each group safe, and moves extra copies to the Trash. |
| Ghost Files | Finds files in `~/Library` left behind by uninstalled third-party apps, skipping Apple files, RemoveMacAI and shared folders, and moves what you pick to the Trash. |
| Uninstall Apps | Any app in Applications together with what it left in Library: settings, caches, containers, saved state, logs and its background items. Apple's apps are never listed. |
| Storage | Old macOS installers, aerial wallpaper videos, iPhone and iPad update files, Xcode build data and device support, unavailable simulators, app caches, Time Machine local snapshots, and Apple's optional apps (GarageBand and its sound library, iMovie, Keynote, Numbers, Pages) |

Two presets get you started. **Recommended** turns Apple Intelligence, analytics and ads off and removes the pop-ups, and leaves alone anything you rely on. **Maximum privacy** adds Game Center and Safari's search suggestions. Both add to what is already applied, and nothing changes until you review it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screens/review-dark.webp">
    <img src="docs/screens/changes-light.webp" alt="Reviewing changes before they are applied" width="600">
  </picture>
</p>

## Command line

| Command | Description |
|---|---|
| `removemacai` | Show the state of Apple Intelligence, then turn it off |
| `removemacai status` | Show each Apple Intelligence feature and the size of its models |
| `removemacai doctor [--json]` | Run a read-only health check on this Mac |
| `removemacai off --keep <features>` | Turn Apple Intelligence off but leave the listed features on |
| `removemacai on` | Turn Apple Intelligence back on and keep the other changes |
| `removemacai tweaks` | List every tweak and whether it is applied (`--json` for scripts) |
| `removemacai apply <tweaks>` | Apply tweaks by name |
| `removemacai apply --preset recommended` | Apply a preset, Apple Intelligence off included |
| `removemacai undo <tweaks>` | Undo tweaks by name |
| `removemacai background` | List other apps' background items; `off` or `on` with their labels |
| `removemacai clean` | Show the space you can get back; name items to move them to the Trash |
| `removemacai update [--yes]` | Download the latest release, check its checksum, signature and notarization, and install it over this app |
| `removemacai large-files [--min <MB>]` | List the biggest files in your home folder, biggest first |
| `removemacai duplicates [--min <MB>]` | Find exact duplicate files in your home folder |
| `removemacai ghosts [--clean-up] [--dry-run] [--yes]` | List or move to the Trash data left in `~/Library` by uninstalled apps |
| `removemacai permissions --clean-up [--yes]` | Remove permissions that apps no longer on this Mac left behind |
| `removemacai permissions [--json]` | List which apps were given each privacy permission |
| `removemacai uninstall [<app>]` | List apps you can uninstall; name one to move it and its leftovers to the Trash (`--dry-run` shows them first) |
| `removemacai export <file>` | Write the configuration profile for an MDM |
| `removemacai export <file> --for iphone\|ipad` | Write an iPhone or iPad profile |
| `removemacai export-setup <file.json>` | Save your current choices to a JSON file |
| `removemacai import-setup <file.json>` | Restore choices from a JSON file (`--dry-run` or `--yes`) |
| `removemacai revert` | Undo everything RemoveMacAI changed |
| `removemacai app` | Open the app |

`apply`, `undo`, `background` and `clean` show the change first and ask. `--dry-run` shows it and stops, and `--yes` skips the question.

Tab completion for zsh, bash and fish is in [completions](completions). Each script says where it goes.

## For Mac admins

`removemacai export` writes the same configuration profile the app installs, so you can deploy it with Jamf, Kandji, Intune or any other MDM:

```sh
removemacai export RemoveMacAI.mobileconfig --preset recommended
removemacai export AI-off.mobileconfig --keep writing-tools
removemacai export Privacy.mobileconfig --no-ai analytics personalized-ads spotlight-web
```

It holds the Apple Intelligence restrictions, the download block for removed models and the locked tweaks. Per-user tweaks such as Finder and Dock settings aren't in the profile; `removemacai apply` sets those on each Mac. `removemacai tweaks --json` reports the state of every tweak for compliance scripts.

## iPhone and iPad

`export --for iphone` or `export --for ipad` writes a profile for that device:

```sh
removemacai export Phone.mobileconfig --for iphone
removemacai export Pad.mobileconfig --for ipad
```

An unsupervised phone only honors the Siri and ChatGPT switches.

## How it works

- **Locked settings** (Apple Intelligence and the tweaks marked with a lock) go in one configuration profile that you approve in System Settings, because macOS requires that. Removing the profile undoes all of them.
- **Other settings** are written the way `defaults write` writes them. RemoveMacAI first records each setting's previous value in `~/Library/Application Support/RemoveMacAI/journal.json`, and undo puts back exactly that value.
- **Models** are removed through Apple's asset service, and the profile points their downloads at a folder that doesn't exist on Apple's own download server, so macOS can't fetch them again.
- **Uninstall Apps** quits the app first, stops its background items, then moves the app and its leftovers to the Trash. You see every item and can untick any before anything moves.
- **Storage** cleanup moves files to the Trash, so they aren't gone until you empty it. Unavailable simulators and Time Machine local snapshots are deleted right away by `simctl` and `tmutil`.

System Integrity Protection stays on, nothing under `/System` is modified, and RemoveMacAI collects no data. It makes no network requests, except to GitHub when you choose Check for Updates… or turn on the weekly check in the app.

## What it doesn't do

- **Delete Apple's built-in apps.** They live on the sealed system volume. Removing them needs System Integrity Protection off, and a failed attempt can leave the Mac unable to start. RemoveMacAI quiets them instead and removes the optional apps that Apple lets you delete.
- **Mass-disable Apple's background services.** With System Integrity Protection on, macOS refuses to unload most of them, and many start again whenever an app asks for them. RemoveMacAI switches off the one that unloads cleanly (the media keys) and other apps' background items.

## FAQ

**Does dictation still work?**
Yes. Dictation is a separate setting, and its speech models are not removed.

**Where do I use Photos Clean Up after keeping it enabled?**
Open a photo in Photos, choose **Edit**, then **Tools > Clean Up**. Photos Clean Up is not a separate switch in System Settings.

**Do macOS updates undo the changes?**
The profile persists across updates. If an update resets one of the other settings, RemoveMacAI shows it as not applied and you can apply it again.

**A macOS update stops partway through its download.**
A profile made by RemoveMacAI 1.3.3 or earlier can cause this: macOS keeps retrying the Apple Intelligence models it blocks for about 2 hours with the Mac awake, then installs the update. To avoid the wait, get the latest version, run `removemacai off` and approve the new profile at least 3 hours before you update macOS. If you keep some features on, add the same `--keep` as before. A download that already started keeps retrying the old address until it times out, even after a restart.

**Storage settings still lists Apple Intelligence after the models were deleted.**
Apple's asset service releases the models right away, but macOS deletes the files on its own schedule. Until then, System Settings > General > Storage keeps counting them under Apple Intelligence.

**Spotlight lost its new look, clipboard history or conversions.**
Reports so far point at two settings. In macOS 27 the Spotlight window runs as a process named Siri, so turning Siri off can change it: run `removemacai off --keep siri` and restart to check. Keeping Siri also keeps the foundation models, about 13 GB. If only web results and conversions are missing, try `removemacai undo spotlight-web`, which Recommended includes.

**Why is a process named Siri still running?**
In macOS 27 the Spotlight window runs as a process named Siri. Some system services also stay loaded; they are protected by System Integrity Protection.

**What stops working when Apple Intelligence is off?**
The features listed above, apps that use Apple's on-device models (the Foundation Models framework and the Use Model action in Shortcuts), Visual Intelligence and natural-language editing in Calendar.

## Requirements

Apple silicon.

| macOS | Status |
|---|---|
| 27 | Supported, tested on 27.0. On 27.0.1, use 0.2.3 or later. |
| 26 | Runs since 1.1.0. Most of the testing has been on 27. |
| 15.1 and later (Sequoia) | In testing, use [1.2.0-beta.1](https://github.com/MotoBwi/RemoveMacAI/releases/tag/v1.2.0-beta.1). Spatial Photos isn't on 15, so it's left out there. |
| 15.0 and earlier | Not supported, Apple Intelligence starts in 15.1 |

## Uninstall

Run `removemacai revert` or click Undo Everything in the app, then delete the app.

## Acknowledgements

The Apple Intelligence part of RemoveMacAI is built on [pared](https://github.com/4evy/pared), a complete working tool by 4evy that first mapped the asset service, the model sets and several of the settings keys. Its license is in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Author

Made by [Bapan Sardar](https://github.com/MotoBwi). You can reach me at sbapan41@gmail.com.

## License

[MIT](LICENSE)
