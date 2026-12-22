<div align="center">

<img src="docs/icon.png" width="112" alt="My Mac Explorer icon">

# My Mac Explorer

A file manager for macOS that works the way Windows users expect, with C and D drives.

<img src="docs/this-mac.jpg" width="820" alt="The This Mac page with C and D shown as drives, and the standard folders below">

</div>

> [!WARNING]
> This is an early version. Keep a backup of important files.

## Features

- **C and D drives:** two folders in your home folder, shown as drives with their used and free space
- **Protected drives:** Finder cannot delete, move or rename the C and D folders by accident
- **Cut and paste** files, with folders always listed first
- **Icons or a list**, with thumbnails of pictures, videos and documents, and a preview pane
- **Tabs, an address bar and a folder tree.** Type `C:\Projects` or `~/Downloads` to go there
- **Right-click** for New Folder, New Text File, Rename, Compress and Properties
- **Tidy Up** sorts loose files into Images, Documents, Videos and so on, and shows the list first
- **The Trash in the app**, with Put Back and Empty Trash
- **Eject** USB drives, and see how far a copy to them has got
- **Careful with your files:** Delete moves to the Trash, only Empty Trash deletes for good, nothing is overwritten without asking, and changes can be undone

## Keys

| Key | Does |
| :--- | :--- |
| <kbd>Return</kbd> | Open |
| <kbd>F2</kbd> | Rename |
| <kbd>⌘</kbd><kbd>X</kbd> <kbd>C</kbd> <kbd>V</kbd> <kbd>Z</kbd>, or with <kbd>⌃</kbd> | Cut, copy, paste, undo |
| <kbd>⌘</kbd><kbd>⌫</kbd> or <kbd>Fn</kbd><kbd>⌫</kbd> | Move to the Trash |
| <kbd>⌫</kbd> | Back |
| <kbd>⌘</kbd><kbd>↑</kbd> | Up one folder |
| <kbd>⌘</kbd><kbd>T</kbd> / <kbd>⌘</kbd><kbd>W</kbd> | New tab / close tab |
| <kbd>Space</kbd> | Quick Look |

## Install

Download `MyMacExplorer.dmg` from the [latest release](../../releases/latest), open it, and drag the app onto **Applications**. The app is not notarized by Apple, so macOS blocks it the first time. Allow it in **System Settings > Privacy & Security > Open Anyway**.

macOS shows the Trash only to apps with **Full Disk Access**, in **System Settings > Privacy & Security**. This is optional. Everything else works without it.

## Build it yourself

You need macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/TahirMansuri/MyMacExplorer.git
cd MyMacExplorer
bash build.sh
```

The script creates `MyMacExplorer.dmg` and opens it. Drag the app onto **Applications**.

## Developer

Made by [Tahir Mansuri](https://github.com/TahirMansuri).

## License

[MIT](LICENSE)
