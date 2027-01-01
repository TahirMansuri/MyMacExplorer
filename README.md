<div align="center">

<img src="docs/icon.png" width="112" alt="My Mac Explorer icon">

# My Mac Explorer

### The file manager a Windows user already knows how to use, on a Mac.

C and D drives, an address bar, cut and paste, and a Recycle Bin — the way you expect them.

<br>

[![Download for macOS](https://img.shields.io/badge/Download_for_macOS-MyMacExplorer.dmg-26969e?style=for-the-badge&logo=apple&logoColor=white)](../../releases/latest/download/MyMacExplorer.dmg)

![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-3a60b8?style=flat-square&logo=apple&logoColor=white)
![Apple silicon and Intel](https://img.shields.io/badge/Apple_silicon_%2B_Intel-universal-3a60b8?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-macOS-F05138?style=flat-square&logo=swift&logoColor=white)
[![MIT license](https://img.shields.io/badge/License-MIT-26a69a?style=flat-square)](LICENSE)

[✨ Features](#-features) • [🚀 Install](#-install) • [⌨️ Keys](#%EF%B8%8F-keys) • [🔐 Permissions](#-permissions) • [🛠️ Build](#%EF%B8%8F-build-it-yourself) • [👤 Developer](#-developed-by)

<br>

<img src="docs/this-mac.jpg" width="820" alt="The This Mac page with C and D shown as drives, and the standard folders below">

</div>

---

> [!WARNING]
> This is an early version. Keep a backup of important files.

## 💡 Why My Mac Explorer?

Coming from Windows, the Mac's Finder feels unfamiliar: no drive letters, no address bar to type a path into, a Trash that behaves differently, and no cut-and-paste for files. My Mac Explorer brings those habits across, while keeping your files safe underneath.

| | macOS Finder | My Mac Explorer |
| :--- | :--- | :--- |
| **Drives** | No C or D | `C:` and `D:` folders, with used and free space |
| **Go to a path** | No address bar | Type `C:\Projects` or `~/Downloads` |
| **Move a file** | Copy, then delete the original | Cut and paste, like Windows |
| **Deleted files** | Trash in the Dock | A Recycle Bin inside the app, with Put Back |

## ✨ Features

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>💽 C and D drives</h3>
      Two folders in your home folder, shown as drives with their used and free space.
    </td>
    <td width="33%" valign="top">
      <h3>🛡️ Protected drives</h3>
      Finder cannot delete, move or rename the C and D folders by accident.
    </td>
    <td width="33%" valign="top">
      <h3>✂️ Cut and paste</h3>
      Move files the Windows way, with folders always listed first.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🗂️ Icons or a list</h3>
      Thumbnails of pictures, videos and documents, with a preview pane.
    </td>
    <td valign="top">
      <h3>🧭 Address bar and tree</h3>
      Tabs, a folder tree, and a bar you can type a path into.
    </td>
    <td valign="top">
      <h3>🖱️ Right-click menu</h3>
      New Folder, New Text File, Rename, Compress and Properties.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🧹 Tidy Up</h3>
      Sorts loose files into Images, Documents, Videos and so on, showing the list first.
    </td>
    <td valign="top">
      <h3>🗑️ Recycle Bin</h3>
      The Trash inside the app, with Put Back and Empty Trash.
    </td>
    <td valign="top">
      <h3>⏏️ Eject drives</h3>
      Remove USB drives safely, and watch how far a copy has got.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>↩️ Undo</h3>
      Changes can be undone, and nothing is overwritten without asking.
    </td>
    <td valign="top">
      <h3>🔒 Your files stay put</h3>
      Delete moves to the Trash; only Empty Trash removes for good.
    </td>
    <td valign="top">
      <h3>🪶 Native</h3>
      Written in Swift for macOS, with no dependencies.
    </td>
  </tr>
</table>

## 🚀 Install

1. **[Download `MyMacExplorer.dmg`](../../releases/latest/download/MyMacExplorer.dmg)** and open it.
2. Drag **My Mac Explorer** onto **Applications**, then open it from there.

> [!IMPORTANT]
> My Mac Explorer is not notarized by Apple, so macOS blocks it the first time. Go to **System Settings > Privacy & Security** and click **Open Anyway**.

## ⌨️ Keys

| Key | Does |
| :--- | :--- |
| <kbd>Return</kbd> | Open |
| <kbd>F2</kbd> | Rename |
| <kbd>⌘</kbd><kbd>X</kbd> <kbd>C</kbd> <kbd>V</kbd> <kbd>Z</kbd> | Cut, copy, paste, undo |
| <kbd>⌘</kbd><kbd>⌫</kbd> or <kbd>Fn</kbd><kbd>⌫</kbd> | Move to the Trash |
| <kbd>⌫</kbd> | Back |
| <kbd>⌘</kbd><kbd>↑</kbd> | Up one folder |
| <kbd>⌘</kbd><kbd>T</kbd> / <kbd>⌘</kbd><kbd>W</kbd> | New tab / close tab |
| <kbd>Space</kbd> | Quick Look |

## 🔐 Permissions

| Permission | Used for | Required |
| :--- | :--- | :---: |
| **Full Disk Access** | Showing and emptying the Trash | Optional |

Full Disk Access is in **System Settings > Privacy & Security**. Everything else works without it. My Mac Explorer makes no network connections.

## 🛠️ Build it yourself

You need macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/TahirMansuri/MyMacExplorer.git
cd MyMacExplorer
bash build.sh
```

The script creates `MyMacExplorer.dmg` and opens it. Drag the app onto **Applications**.

The code is in [`Sources`](Sources): the drives and paths in `Paths.swift`, file actions in `FileOps.swift`, the icon and list views in `FileGrid.swift` and `FileTable.swift`, and Tidy Up in `Tidy.swift`.

<details>
<summary><b>📦 Publish a new version</b></summary>

<br>

1. Change the version in `build.sh` and the notes in `docs/release-notes.md`, then push to `main`.
2. [Create a release](../../releases/new) with a new tag, such as `v0.2.1`, and leave its description empty.

GitHub builds the `.dmg` and attaches it to the release.

</details>

## 👤 Developed by

<table>
  <tr>
    <td width="130" align="center" valign="middle">
      <a href="https://github.com/TahirMansuri"><img src="https://github.com/TahirMansuri.png?size=200" width="100" alt="Tahir Mansuri"></a>
    </td>
    <td valign="middle">
      <h3>Tahir Mansuri</h3>
      <b>Lead System Engineer &amp; HOD, IMRD College</b><br>
      8+ years of experience in IT, systems engineering and software development
      <br><br>
      <a href="https://github.com/TahirMansuri"><img src="https://img.shields.io/badge/GitHub-TahirMansuri-181717?style=flat-square&logo=github" alt="GitHub: TahirMansuri"></a>
      <a href="https://github.com/TahirMansuri/DockGlance"><img src="https://img.shields.io/badge/Also_by_Tahir-DockGlance-8e5bd6?style=flat-square" alt="Also by Tahir: DockGlance"></a>
    </td>
  </tr>
</table>

## 🤝 Contributing

Found a bug or have an idea? [Open an issue](../../issues) or send a pull request.

If My Mac Explorer helps you, a ⭐ helps other people find it.

## 📄 License

Released under the [MIT License](LICENSE). © 2026 Tahir Mansuri
