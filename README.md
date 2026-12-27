# Arcus

**English** · [Español](README.es.md)

Send files and chat between Android, Windows, Mac and Linux on the same Wi-Fi. Free, with no account.

![Arcus on a Windows PC, showing an Android phone, a MacBook, a tablet and a Linux laptop nearby](docs/images/devices-en.png)

## What it does

- **Finds your devices.** Open Arcus on both and they show up in the list. No IP addresses and no cables.
- **Sends files directly.** Up to 30 at a time. On the same Wi-Fi they go from one device to the other without passing through a server.
- **Chats.** Every device has its own conversation, with messages and files together. The history stays on your devices, and it works without Internet.
- **Shares the clipboard.** Copy on one device and paste on another. It is off until you turn it on.
- **Reaches devices without Arcus.** Show a QR code or an 8-digit code, and any other phone or computer can join from its browser. On a computer, the page shows its own QR code for Arcus on Android to scan. The page is in English, Spanish and Chinese.

![A conversation in Arcus with messages and files](docs/images/chat-en.png)

## Download

Get it from the [website](https://arcus-site.arcus-lqme.workers.dev) or from [Releases](https://github.com/LQME333/ARCUS/releases/latest).

| System | File | Needs |
| --- | --- | --- |
| Windows | `Arcus-Windows-x64.zip` (most PCs) or `Arcus-Windows-arm64.zip` | Windows 10 or later |
| macOS | `Arcus-macOS.dmg` | Apple Silicon and macOS 26 or later |
| Android | `Arcus-Android.apk` | Android 10 or later |
| Linux | `Arcus-Linux-x64.tar.gz` or `Arcus-Linux-arm64.tar.gz` | A desktop with X11 or Wayland |
| HarmonyOS | In review at AppGallery | HarmonyOS 6.0 or later |

There is no iPhone app.

### The first time you open it

Arcus does not have paid signing certificates yet, so your system will warn you:

- **Windows:** unzip the whole folder, open `Arcus.exe`, then choose **More info → Run anyway**.
- **macOS:** drag Arcus to Applications and open it. Then go to **System Settings → Privacy & Security** and choose **Open Anyway**.
- **Android:** allow your browser to install apps.
- **Linux:** unpack it and run `sudo ./install.sh` in that folder.

`SHA256SUMS` in each release has the checksum of every file.

## How to use it

1. Install Arcus on both devices and connect them to the same Wi-Fi.
2. Press the arrow next to a device and choose the files. The other device presses **Accept**.
3. Press the speech bubble to chat.

**A device doesn't show up?** Check that both are on the same network and that neither uses the guest Wi-Fi. Allow Arcus if Windows asks about the firewall. Many office, school and hotel networks don't let devices see each other.

## Privacy

- On the same Wi-Fi, files, messages and clipboard text go directly between your devices. **They are not encrypted yet**, so use Arcus on networks you trust.
- Arcus Web, the browser version, does go through a server. It accepts files of up to 32 MB and keeps messages and files for up to 7 days, and the server can read them. Don't use it for sensitive files.
- The apps ask GitHub for a new version once a day. You can turn that off in Settings.

More in the [privacy policy](https://arcus-site.arcus-lqme.workers.dev/privacy).

## Build it yourself

| Folder | What it is |
| --- | --- |
| `macOS/` | Swift. `python3 scripts/build-macos.py` |
| `desktop/` | Windows and Linux, Electron. `npm install`, then `npm run package:win` or `npm run package:linux` |
| `android/` | Java, without Gradle. `zsh scripts/build-android.sh` |
| `harmonyOS/` | ArkTS, for DevEco Studio |
| `web/` and `site/` | Arcus Web and the download page, on Cloudflare Workers |

The technical details, tests and limits are in the [Spanish README](README.es.md).

## Credits

Transfers on the local network use the format of the [open LocalSend protocol](https://github.com/localsend/protocol). Thanks to its authors for publishing it. The code of Arcus is its own, and the chat, the clipboard and the web client are not part of that protocol. Arcus is an independent project, is not affiliated with LocalSend and does not connect to its apps.

Questions and ideas are welcome in [Issues](https://github.com/LQME333/ARCUS/issues).
