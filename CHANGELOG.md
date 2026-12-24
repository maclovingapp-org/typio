# Changelog

## 2.3.2 — 2026-12-24

- Folder sync can no longer delete snippets on your other Macs when a library fails to open or you quit in the middle of a sync.
- An encrypted sync folder stays encrypted while its files are still downloading.
- If an expansion gets stuck, your keyboard comes back after a moment.
- Something you copy between two quick expansions is kept.
- Connecting two large snippet libraries takes far less time.

## 2.3.1 — 2026-12-19

- Typio has a new app icon: a yellow keyboard key with a pixel lightning bolt.
- The menu bar icon now matches it, and fades when Typio is paused or can't expand shortcuts.

## 2.3.0 — 2026-11-30

- When another app turns on macOS Secure Input, which stops all shortcuts from expanding, Typio now says so in the menu bar and names the app.
- Shortcuts typed quickly right before Space or Return no longer sometimes fail to expand.
- The About window shows Macloving's updated company details.

## 2.2.0 — 2026-11-21

- Settings has a new sidebar with search, so you can find any setting by name or by what it does.
- The Settings window keeps the same size when you switch pages.
- Selected snippets no longer show lines running through their highlight.
- Help › Typio Website now opens Typio's page on macloving.app.

## 2.1.0 — 2026-11-13

- New welcome for first-time users, with a first snippet to try and a one-click way to join your other Macs.
- Snippets now expand after you press Space by default. You can change this in Settings › Expansion.
- Sync through Dropbox or Google Drive without hunting for a folder: Typio finds it for you.
- A new help button in Settings › Data explains how to set up sync on each Mac.

## 2.0.0 — 2026-11-07

- New window design: a translucent frame, an always-visible sidebar, and search and actions in a Liquid Glass bar.
- Cleaner, more consistent text sizes throughout the app.

## 1.6.0 — 2026-11-07

- New Stats section in the sidebar: see how much typing Typio has saved you today, this week, this month, this year and all time.
- Charts of your time saved, your top snippets, your current streak and your best day.
- Your stats sync between your Macs through Folder or iCloud sync.
- All Time starts with an estimate of how much you've already used your snippets.
- Typio keeps only daily counts, never what you type.

## 1.5.7 — 2026-11-06

- Sharper app icon.

## 1.5.6 — 2026-11-06

- Updated the app icon with a deeper background.

## 1.5.5 — not released

- Skipped: tagged by mistake without its change and never published.

## 1.5.4 — 2026-11-06

- Refreshed app icon.

## 1.5.3 — 2026-11-06

- New app icon and menu bar icon.

## 1.5.2 — 2026-11-04

- Now built for Apple silicon Macs.

## 1.5.1 — 2026-11-02

- New About window with links to the Macloving website, support and privacy policy.

## 1.5.0 — 2026-11-01

- Browse every snippet in a panel with Option-Shift-Space
- Sync your library between Macs with iCloud
- Typio now updates itself from Macloving, with an option to get beta updates
- After this update, macOS asks once more for Accessibility access

## 1.4.0 — 2026-10-08

- Sync the library between Macs through a shared folder

## 1.3.1 — 2026-10-08

- Bring the library window to the front when opened from the menu bar

## 1.3.0 — 2026-10-07

- Drive the window and Quick Search from an incremental library index

## 1.2.0 — 2026-10-07

- Keep the shortcut index up to date incrementally
- Do each save's derived work once
- Open Quick Search faster and reuse what it prepared
- Smaller release binary, leaner startup and keystroke path
- Remove the search code the app no longer uses
- Keep the README's explanation of drafts and view reuse

## 1.1.0 — 2026-10-07

- Time the search index by its best of three runs
- Make both searches fast enough for slow Macs
- Keep sample-data debug sessions off the keyboard

## 1.0.0 — 2026-09-25

- Set up Xcode project, build configuration and repository
- Add TypioCore with shortcut validation, search and variable tokens
- Add versioned SwiftData models and snippet store with undo
- Build three-pane library window with sidebar, list and editor
- Add README
- Keep menu shortcuts in sync with the library selection
- Stop shortcut messages from stretching the window
- Keep typing and navigation fast with thousands of snippets
- Refine Trash, group rename and conflict states
- Handle long names and shortcuts, tighten Settings spacing
- Describe performance design and known limitations
- Add shortcut matcher and expansion engine to TypioCore
- Expand shortcuts system-wide
- Add expansion settings, excluded apps and permission status
- Fit the sidebar status card and Settings panes to their content
- Resolve date, time, clipboard and cursor variables on expansion
- Add a precomputed search index for Quick Search
- Add configurable global shortcuts with a recorder
- Run from the menu bar with pause, login item and window lifecycle
- Add Quick Search, a keyboard-driven snippet launcher
- Import and export snippets as versioned JSON, and reset Typio
- Add Shortcuts, Data and About settings; test system integration
- Add a three-step onboarding with a live first-snippet test
- Describe the complete app, how expansion works and its limits
- Add formats, date shifts and clipboard options to variables
- Start new shortcuts with ; by default
- New Liquid Glass app icon and matching menu bar icon
- Play a small pop after a snippet expands
- Explain Accessibility clearly and guide people through allowing it
- Sync the library through iCloud on signed builds
- Version every build from git and cut releases with one command
- Guard keystroke speed with a large library
- Stamp the version after Xcode writes Info.plist
