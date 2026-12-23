<p align="center">
  <a href="https://macloving.app/apps/typio"><img src="docs/icon.png" width="128" height="128" alt="Typio app icon"></a>
</p>

<h1 align="center">Typio for Mac</h1>

<p align="center"><strong>Type a short shortcut, get your saved text, in any app.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/typio"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/typio">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Spend less time retyping addresses, replies and sign-offs, wherever you write.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Typio is a text expander. You save text under a short shortcut such as ;email or ;thanks, and when you type the shortcut, Typio swaps in the saved text.

It's for anyone who writes the same things again and again: support replies, signatures, meeting links. It runs from the menu bar, so it keeps working whether or not its window is open.

Use it to:

- Answer common questions in seconds
- Keep your wording and sign-offs consistent
- Have the same library on every Mac you use

## Features

- **Flexible triggers:** Expand straight away, or after Space, Return, Tab or punctuation.
- **Variables:** Add dates, times and clipboard text with formats and date shifts, and choose where the cursor lands.
- **Quick Search:** Press Option-Space to find and insert a snippet from anywhere.
- **Browse Snippets:** Press Option-Shift-Space for a panel with every snippet by group and its full text.
- **Organized library:** Groups, favorites, sorting, undo and warnings about duplicate or ambiguous shortcuts.
- **Sync your way:** Use iCloud or a folder in Dropbox or Google Drive, with an optional passphrase for folder sync.
- **App exclusions:** Turn expansion off in apps you choose, or pause it from the menu bar.
- **Import and export:** Save your library to a file and bring it back whenever you like.

## Install

1. [Download Typio](https://macloving.app/download/typio) from macloving.app.
2. Open the disk image and drag Typio to Applications.
3. Open it. Typio checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon

### Permissions

| Permission | Why |
| --- | --- |
| Accessibility | To notice your shortcuts as you type and replace them in the app you're using. |

## Privacy

- **Network:** Only checks macloving.app for updates, and iCloud if you choose iCloud sync.
- **Your data:** Your snippets are stored on your Mac, and in your private iCloud or your chosen sync folder if you turn sync on. No account or analytics.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Does Typio record what I type?

No. It holds only as many recent characters as your longest shortcut, in memory, and clears them when you click or switch apps.

### Does it work in password fields?

No. Typio stops expanding while macOS Secure Input is on, which password fields use.

### Will it overwrite my clipboard?

Where it can't insert text directly, Typio pastes and then puts your clipboard back exactly as it was.

### Does folder sync need an account?

No. Typio only reads and writes files in the folder; Dropbox, Google Drive or iCloud Drive does the syncing.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/typio.git
cd typio
open Typio.xcodeproj
```

Pick the **Typio** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/typio/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Capture Duo](https://macloving.app/apps/captureduo): Record your screen and yourself, then edit or share it.
- [ChatBase](https://macloving.app/apps/chatbase): Messenger and Instagram messages in one Mac window.
- [ClipboardPop](https://github.com/maclovingapp-org/ClipboardPop): A fast, private clipboard history in your menu bar.
- [Laterly](https://github.com/maclovingapp-org/Laterly): Save links to read later, and keep a clean copy of every article on your Mac.

See [all apps](https://macloving.app/apps).

## License

Typio is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Typio names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
