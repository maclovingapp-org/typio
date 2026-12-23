# Working on Typio

## Status

All five planned phases are built:

- **Library:** a three-column window (sidebar, list, editor), groups, Favorites, Trash, search, sorting, drag and drop, undo, and detection of duplicate or ambiguous shortcuts.
- **Expansion:** works system-wide with five triggers (Immediately, Space, Return, Tab, Punctuation), app exclusions and Secure Input safety. Text is replaced through Accessibility where possible, or pasted with the clipboard restored.
- **Variables:** `{{date}}`, `{{time}}`, `{{clipboard}}` and `{{cursor}}`, with formats, date shifts and clipboard transforms (see [Variables](#variables)).
- **System integration:** a menu bar item with pause and resume, Quick Search (⌥Space) for finding and inserting snippets from anywhere, and Browse Snippets (⌥⇧Space), a panel with every snippet by group and the selected one's full text. Global shortcuts can be recorded in Settings. Typio can launch at login and keeps running without its window.
- **Data:** versioned JSON import and export, Reset, and sync between Macs through a folder that Dropbox, Google Drive or iCloud Drive keeps in sync (see [Folder sync](#folder-sync)), or through iCloud for signed builds (see [iCloud sync](#icloud-sync)).
- **Stats:** a Stats row in the sidebar shows how much typing Typio has saved today, this week, this month, this year and all time, with charts, top snippets, a streak and your best day (see [Stats](#stats)).
- **First run:** onboarding built on MaclovingKit's `MaclovingOnboarding` template (`TypioOnboarding`): what Typio does, Accessibility with its live status, a first snippet to try (or joining another Mac's sync folder), and where things are. It shows once, can be skipped, and reopens from Help › Welcome to Typio. Debug builds render every page, light and dark, with the `onboardingSnapshots:<dir>` automation command.

## Variables

Clicking Date, Time or Clipboard below the editor opens their options with a live preview; Option-click inserts the default. To change a variable already in a snippet, put the insertion point inside it and click its button, or right-click it and choose Edit Date Format… (or Time, or Clipboard).

Options can also be typed by hand as `{{name [±offset]… [:format]}}`:

| Variable | Examples | Result on 23 Sep 2026, 11:06 (en_US) |
|---|---|---|
| Date | `{{date}}` · `{{date:medium}}` · `{{date:short}}` · `{{date:full}}` · `{{date:iso}}` | September 23, 2026 · Sep 23, 2026 · 9/23/2026 · Wednesday, September 23, 2026 · 2026-09-23 |
| Date pattern | `{{date:dd/MM/yyyy}}` · `{{date:d MMM yyyy}}` · `{{date:EEEE}}` · `{{date:'Week' w}}` | 23/09/2026 · 23 Sep 2026 · Wednesday · Week 39 |
| Date shift | `{{date +7d}}` · `{{date -1w:iso}}` · `{{date +1mo +1d:d MMM}}` | September 30, 2026 · 2026-09-16 · 24 Oct |
| Time | `{{time}}` · `{{time:medium}}` · `{{time:12h}}` · `{{time:24h}}` · `{{time:HH:mm:ss}}` · `{{time +90min:24h}}` | 11:06 AM · 11:06:00 AM · 11:06 AM · 11:06 · 11:06:00 · 12:36 |
| Clipboard | `{{clipboard}}` · `:trimmed` · `:singleline` · `:uppercase` · `:lowercase` · `:titlecase` | The copied text, as is or transformed |
| Cursor | `{{cursor}}` | Where the insertion point lands after expanding |

Formats other than the keywords are [Unicode date patterns](https://www.unicode.org/reports/tr35/tr35-dates.html#Date_Field_Symbol_Table); put literal text in single quotes. Offset units are `min`, `h`, `d`, `w`, `mo` and `y`; a bare `m` is rejected because it could mean minutes or months. Month and day names follow your language and region. A variable Typio can't read, such as `{{date +3q}}`, is shown in grey in the editor and expands exactly as written.

## Folder sync

Settings → Data → Sync keeps every Mac's library the same through a folder another app syncs. **Dropbox** and **Google Drive** need no browsing: `CloudFolderProvider` finds the account in `~/Library/CloudStorage` (or a legacy `~/Dropbox`) and uses `Apps/Typio` or `My Drive/Typio`, so every Mac lands on the same folder; with several accounts it asks which, and if the app isn't installed it offers a download link or a folder picker. **Other Folder…** takes any folder (iCloud Drive, a network share); choose the same one on each Mac. The ? on the Folder row explains setup and troubleshooting. Typio never signs in to anything; it only reads and writes files. A new Mac can join from the onboarding's first-snippet page, which offers a Dropbox or Google Drive folder another Mac already uses.

```
<chosen folder>/Typio Sync/
  folder.json                  which folder this is, and its encryption
  Macs/<id>.typio-sync         one file per Mac, written only by that Mac
  Snapshots/<date> <Mac>.typio-snapshot   daily, kept 30 days
```

- **No conflicted copies.** Each Mac writes only its own file and reads the others', so the cloud app never sees two Macs writing one file.
- **Latest edit wins**, per snippet, group, excluded app and setting. Each Mac compares its library with what it last wrote, so every kind of change is noticed, even ones that don't update an edit date; an edit made offline competes by when it was made. Deletions are remembered for 180 days so a Mac that was away can't bring things back. All of this lives in `SyncMerge` (TypioCore) as pure functions.
- **What syncs:** snippets, groups, the Trash, excluded apps, expansion settings (trigger, prefix, capitalization, sound), global shortcuts and typing stats. Use counts add up across Macs.
- **First connection merges** both libraries. Snippets made separately on each Mac with the same name, shortcut and text aren't duplicated.
- **As soon as it happens.** Typio writes a few seconds after a change and watches the folder with FSEvents, so another Mac's changes appear as soon as the cloud app delivers them. No polling; it also catches up after sleep. Undownloaded iCloud Drive files are requested automatically.
- **Optional passphrase.** Files are sealed with AES-256-GCM using a key derived with PBKDF2-SHA256 (600,000 iterations). Each Mac enters the passphrase once and keeps the key in its Keychain; the passphrase itself is never stored.
- **Snapshots** are ordinary Typio exports (sealed if the folder is encrypted). Restoring one brings back deleted snippets and earlier versions of edited ones, on every Mac, and keeps snippets added since.
- **Turning sync off** keeps this Mac's library; the folder and other Macs are untouched.
- **Cheap to run.** With 5,000 snippets (Release), a sync with nothing to do takes 13 ms and one after an edit 60 ms, most of it off the main thread; the file is about 4 MB. A typical library's file is a few hundred KB.

Folder sync and iCloud sync are mutually exclusive. `FolderSyncTests` simulates two Macs sharing one folder.

## iCloud sync

Snippets, groups, excluded apps and typing stats can sync through the user's private CloudKit database, using SwiftData's built-in mirroring. Choose it in Settings → Data → Sync; it's never on unless chosen, and only one of Folder and iCloud runs at a time. Switching to or from iCloud takes effect after a relaunch, which Settings offers.

Builds signed with your team include `Config/Typio.entitlements` (iCloud container `iCloud.com.macloving.typio`, CloudKit, push so CloudKit can announce changes, and the Keychain group `com.airlystudio.macloving` that Macloving apps share), set in `Config/Typio.xcconfig`; Xcode's automatic signing keeps the App ID and profiles up to date. Builds without the entitlement detect that and keep the library local, and Settings says why.

CloudKit can't enforce unique IDs, so `SyncMaintenance` merges duplicates (keeping the most recent edit) at launch and after each batch of changes from iCloud. The schema moved to `TypioSchemaV2` for sync (no unique constraints, an optional relationship); the library is copied to `Backups/` beside it before each schema upgrade.

## Stats

Each expansion adds the characters it saved (the text inserted, with variables filled in, minus the shortcut typed; all of it from Quick Search or Browse Snippets) to a row for that Mac, snippet and day. Time is that at 40 words a minute. Rows are counts and identifiers only, never what was typed. They aren't part of exports or Reset, and deleting a snippet keeps its share of the totals.

- **Days** are the calendar date where the Mac was at the time (`yyyymmdd`), so Tuesday's typing stays on Tuesday after travelling. Weeks start on the day the Mac's region uses.
- **No double counting.** Only one Mac ever adds to a row and its numbers only grow, so merging takes the larger number instead of adding, and is safe to repeat in any order (`TypingStatsHistory`, TypioCore). Totals add up different rows.
- **Folder sync** carries the whole history in each Mac's file (`stats`; older versions ignore it), so it outlives a Mac that stops syncing.
- **iCloud sync** carries `TypingStat` rows like any other model. `SyncMaintenance` merges copies of a row.
- **Past use** can't be dated, so on first launch each snippet's use count becomes an All Time estimate (uses × today's length). Estimates sit under one shared key and the smallest wins: a Mac that updates later has a larger use count only because it includes uses already in real rows.
- **Reset** can't just delete rows, because a Mac that hasn't heard would bring them back. A history belongs to the reset it follows; the newest wins and older rows are dropped. `TypingStat.resetMarkerDay` carries a reset through iCloud.

**Before releasing a schema change, deploy the CloudKit schema.** Developer ID builds use CloudKit's Production environment, which can't create record types by itself. New types and fields (such as `CD_TypingStat`, added with `TypioSchemaV3`) have to exist in the Development environment and be deployed to Production in the CloudKit Console (container `iCloud.com.macloving.typio`) before the release ships, or that Mac's iCloud exports may fail. To create them, run a Debug build with `-TypioUseSampleData YES -TypioInitializeCloudKitSchema YES` (`Debug/CloudKitSchemaSetup.swift`; it uses a throwaway store, never the real library), then choose Deploy Schema Changes… in the console. A deployment can't be undone, so check its list of changes first.

## Requirements

- macOS 26 or later. Typio uses the Liquid Glass APIs introduced in macOS 26.
- Xcode 26 or later (developed with Xcode 27 and Swift 6.4)

## Building

```sh
git clone https://github.com/maclovingapp-org/typio.git
cd typio
open Typio.xcodeproj
```

Choose the **Typio** scheme and run. From the command line:

```sh
xcodebuild -project Typio.xcodeproj -scheme Typio -configuration Debug build
```

### Signing

Every build is signed automatically with your team (`Config/Typio.xcconfig`): Apple Development for builds from Xcode, Developer ID for releases. Xcode keeps the App ID (`com.macloving.typio`; it was `app.typio.Typio` before Macloving, and the first launch copies preferences from that domain), the iCloud container and the provisioning profiles up to date; command-line builds pass `-allowProvisioningUpdates`. `Config/Local.xcconfig` (gitignored) is for personal overrides only.

macOS ties the Accessibility permission to the app's signature. Builds signed by the team keep it across updates, so it's granted once.

### Development data

Debug builds can launch with realistic sample data in a throwaway in-memory store. The real library is never touched:

```
-TypioUseSampleData YES              # sample groups and snippets
-TypioStressSnippetCount 5000        # plus N generated snippets
```

The scheme includes the first argument, disabled by default. Enable it under *Edit Scheme → Run → Arguments*. Sample data is compiled only into Debug builds.

## Testing

```sh
xcodebuild -project Typio.xcodeproj -scheme Typio test      # everything
cd Packages/TypioCore && swift test                         # core logic only, in seconds
```

- `Packages/TypioCore/Tests`: the expansion engine (triggers, boundaries, backspace, similar shortcuts, Unicode and emoji), shortcut validation, search, variables, and import/export
- `TypioTests`: the store, library behavior, editor drafts, key event translation, insertion policy, the shortcut index, import merging, global shortcuts, Quick Search and onboarding

## Architecture

```
Typio/
  App/            App entry point and menu commands
  Models/         SwiftData models (versioned schema: TypioSchemaV3)
  Persistence/    Model container, SnippetStore (all mutations and undo), TypingStatsStore, sample data
  Library/        Main window: LibraryModel (UI state and actions), sidebar, list, editor, stats
  Expansion/      Event tap, Accessibility replacement, paste fallback, permission, ExpansionService
  QuickSearch/    The launcher panel
  MenuBar/        Status item menu
  Shortcuts/      Global hot keys and the shortcut recorder
  Onboarding/     First-run pages for the MaclovingOnboarding template
  Settings/       Preferences and the Settings window
  DesignSystem/   Spacing, layout, typography, symbols and the single Liquid Glass helper
  Debug/          Debug-only UI automation (see below)
Packages/TypioCore/
  UI-independent logic: ExpansionEngine, ShortcutMatcher, ShortcutValidator,
  SnippetRenderer (variables), FoldedText and SnippetSearchIndex (search),
  TypingStatsHistory and TypingStatsInsights (stats), import/export formats
```

Principles:

- **Logic lives in TypioCore.** It has no SwiftUI or AppKit, so it's quick to test. That includes the expansion engine, which only ever sees abstract keystrokes.
- **All mutations go through `SnippetStore`.** Persistence and undo are in one place. Undo actions capture ids, not model objects.
- **Views stay small.** `LibraryModel` owns selection, focus and the actions shared by menus, toolbars and context menus.
- **AppKit where it matters.** The content editor is an `NSTextView`. That gives native undo, the find bar, exact insets and live variable highlighting.
- **Performance holds up at scale.** The editor edits a draft that saves after a one-second pause, when the selection changes, and before quit; otherwise every keystroke would refresh every query. Filtering and sorting don't depend on the selection, so arrow keys stay cheap, and one editor view is reused across snippets. SwiftData property access is slow enough to matter across thousands of objects, so hot paths read each property once into plain values before sorting or indexing. Measured on Apple silicon with 5,000 snippets in a Release build: a keystroke costs about 1.4 µs in the expansion engine; saving after an expansion takes 2 ms and after an edit 8 ms, and with the window open an edit costs 20 ms in total including re-sorting and re-checking the list; Quick Search opens in about 20 ms after a change and instantly otherwise, and searches in about 2 ms per keystroke; the library filters in under 1 ms per keystroke. Idle Typio has no wakeups. `PerformanceBaselineTests` records these numbers (set `TYPIO_BASELINE_FILE`), and the speed tests in TypioCore guard the hot paths.
- **One incremental library index.** The window and Quick Search don't use SwiftData queries for snippets: a query refetches every snippet after every save. `LibraryIndex` holds each snippet as a plain `SnippetRecord` (with its sort key and folded search text) and updates only the snippets each save reports changing; the expansion service does the same for its shortcut index. Everything that changes the library saves, so the index can't miss a change; new snippets are saved at once and removed again if left blank.
- **One window surface, one card.** The sidebar and margins are a single translucent material; a rounded card holds the top bar, list and editor. Both are drawn directly in `LibraryView`, with the bar's controls in `DesignSystem/TopBar.swift`, because a navigation split view and the system toolbar would pin the bar to the window's edge and give the sidebar its own surface. Colors are system colors and the user's accent color; type is the system font at 11, 13, 15 and 22 pt.
- **Glass is used sparingly.** Typio adds Liquid Glass only to the top bar and floating controls, via `DesignSystem/Glass.swift`.

### Data

The library is stored at `~/Library/Application Support/Typio/Typio.store`. The schema is versioned (`TypioSchemaV3` with `TypioMigrationPlan`), so later releases can migrate it. `Snippet.kindRaw` is reserved for snippet types beyond plain text.

## How expansion works

1. An event tap on its own thread watches keystrokes. It needs Accessibility permission, not Input Monitoring. It ignores Typio's own synthetic events and stops under Secure Input, while an input method is composing (Japanese, Chinese, Korean), in excluded apps, and inside Typio itself.
2. `ExpansionEngine` keeps at most the longest shortcut plus one character, in memory only. It clears that on every click, app switch, arrow key, or ⌘ or ⌃ shortcut. A shortcut matches only at the start of a word, and ambiguous shortcuts never expand.
3. `TextInjector` replaces the shortcut:
   - **Native text views:** through Accessibility. Typio first checks that the text before the caret is exactly the shortcut, then reads the result back. It's one undoable edit and doesn't touch the clipboard.
   - **Web pages, Electron apps and terminals,** or when Accessibility can't do it: Backspace, then paste. The clipboard is restored about ¾ of a second later, unless something else was copied in the meantime. Changing web fields through Accessibility would skip the input events web apps rely on, and typing text key by key triggers auto-closing brackets and send-on-Return.
4. Keystrokes typed during an expansion are held and replayed afterwards, in order.

## Permissions

Typio asks for one permission, **Accessibility**, so it can notice shortcuts and replace them. It never stores or logs what you type, and never watches password fields. It doesn't use Input Monitoring, Apple Events, the camera, microphone, location, contacts or the network (iCloud sync, when on, goes through Apple's own CloudKit).

The one other prompt macOS may show is for the **clipboard**: to paste into browsers, Electron apps and terminals, Typio borrows the clipboard for a moment and then restores what was there. If macOS asks, choose Always Allow. If clipboard access is denied, Typio still pastes but can't restore your previous clipboard.

Global shortcuts use the Carbon hot key API and launch at login uses `SMAppService`; neither needs a permission.

Typio isn't sandboxed. The APIs a text expander relies on aren't available to sandboxed apps, so it's distributed outside the Mac App Store. Hardened Runtime is on.

## Known limitations

- **Unsigned builds:** macOS ties the Accessibility grant to the exact binary, so each new build must be re-enabled (remove the old Typio entry first). Sign with a development team to avoid this.
- **Dead keys:** shortcuts containing characters typed with dead keys (for example é typed as ⌥E then E) aren't recognized.
- **Return and Tab triggers:** these ignore `{{cursor}}`, because the key they re-send would land at the moved caret.
- **Paste fallback:** a very slow app may read the clipboard after it has been restored. Excluding that app in Settings is the workaround.
- **Terminals:** multi-line snippets pasted into a shell run as commands, unless the shell supports bracketed paste.
- **Testing:** real-world expansion has been checked in Notes. Other apps are covered by unit tests of the engine, but not yet tested end to end.
- **Accessibility settings:** Increase Contrast and Reduce Transparency rely on the system's adaptive materials and haven't been checked visually.
- **Very large libraries:** with 5,000 or more snippets, saving an edit takes about 0.2 s in Debug builds. It happens after typing pauses.

## Repository workflow

- Git with a Bitbucket Cloud remote. `main` is the primary branch. Larger work goes on `feature/<name>` branches (for example `feature/expansion-engine`).
- Commit messages use short prefixes: `feat:`, `fix:`, `ui:`, `refactor:`, `test:`, `docs:`, `chore:`.
- Connect the remote with:

  ```sh
  git remote add origin git@bitbucket.org:<workspace>/typio.git
  git push -u origin main
  ```

- No CI yet. macOS builds need macOS build agents, so local Xcode builds are the source of truth. If CI is added later, it will use `bitbucket-pipelines.yml` with a real macOS runner.

### Debug automation

When launched with `-TypioDebugAutomation YES`, Debug builds accept commands as distributed notifications (`app.typio.debug`). They turn into key events inside Typio's own process. This is used for scripted UI checks without system-wide event posting. It isn't compiled into Release builds.
