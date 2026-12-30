# Sidepier

**A free, open-source extra dock for Mac.** Put your folders, files, apps and live widgets on any edge of the screen. The dock slides in when the pointer touches the edge and hides when it leaves. No account, no ads, no analytics.

[Türkçe](README.tr.md) · [Download](../../releases/latest)

![Sidepier with a folder dock on the left, apps on top and widgets on the right](docs/hero-en.jpg)

![Docks sliding in, a folder opening and the music player](docs/demo.webp)

Sidepier used to be called *Rıhtım*. The settings of the old app carry over: quit it, delete it and put Sidepier in its place. If it opened at login, switch that on again. If you already have a **Rıhtım** folder in your home folder, Sidepier keeps using it.

## What it does

- **Cleans up your Desktop.** Drag Desktop folders and files onto the dock. They move to a **Sidepier** folder in your home folder, and *Put back on Desktop* brings them back. You can turn the moving off. Sidepier never deletes anything on its own.
- **Opens folders in place.** Click a folder to see its contents with real icons and previews. Search in it, go into subfolders, press Space for Quick Look, drag files in and out.
- **Uses any edge, or all four.** Left, right, top and bottom docks can be on at the same time.
- **Finds files.** ⌥⌘F searches all the folders in your docks as you type.
- **Holds files for you.** The Shelf keeps files at hand until you drop them somewhere else, and can share them with AirDrop.
- **Shows live widgets.** Music (Spotify, Music, browsers), clock, date, next calendar event, weather, battery, CPU, memory, Pomodoro and web links.
- **Switches profiles.** Keep separate dock sets, such as Work and Home, and switch with a shortcut.
- **Works from the keyboard.** ⌥⌘D opens the dock; arrow keys move, Return opens, ⌘Z undoes.
- **Looks the way you like.** Glass, solid or clear background, light or dark, icon size, labels, magnification, and a separate look for each dock.

| Folder contents | Music player |
|---|---|
| ![A folder opened from the dock](docs/folder-en.jpg) | ![Music player opened from the dock](docs/music-en.jpg) |

![Widget settings](docs/settings-en.jpg)

The app is in English and Turkish.

## Install

Requires macOS 14 or later. Runs on Apple Silicon and Intel.

1. Download `Sidepier-….zip` from [Releases](../../releases/latest), open it and drag **Sidepier** to **Applications**.
2. Open the app. macOS will refuse the first time, because the app is not registered with Apple's paid developer program. Click **Done**.
3. Go to **System Settings › Privacy & Security**, find Sidepier near the bottom and click **Open Anyway**. You do this once per version. On macOS 14, right-click the app and choose **Open** instead.
4. Drag a folder to the left edge of the screen. The dock opens and takes it.

Each release page lists the SHA-256 of the zip. If you would rather not run a downloaded build, [build it yourself](#build-from-source).

## Permissions and privacy

- Sidepier does not need Screen Recording, Accessibility or Full Disk Access.
- macOS asks for Desktop access the first time you move something from the Desktop, and for Calendar access only if you add the Calendar widget. It can ask again after an update.
- Only two widgets use the internet, and only if you add them. **Weather** sends the city you typed and its coordinates to [Open-Meteo](https://open-meteo.com). **Web link** loads the home page of the site you added and the icon that page points to, which can be on another server. All of these servers can see your IP address. Without them Sidepier makes no network connections.

## Known limits

- Unread badges are experimental, and many apps do not provide them.
- Use with more than one display has had little testing. Reports are welcome.
- The Music widget relies on a private macOS framework, so a macOS update can break it.

## Build from source

You need the Command Line Tools, not Xcode.

```bash
scripts/build.sh      # build.noindex/Sidepier.app
scripts/install.sh    # builds, copies to ~/Applications and opens it
scripts/package.sh    # dist/Sidepier-<version>.zip
```

Want to help? See [CONTRIBUTING.md](CONTRIBUTING.md). Found a security problem? See [SECURITY.md](SECURITY.md).

## Credits

- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) v0.8.0 (BSD-3-Clause, © Jonas van den Berg and contributors) reads and controls what is playing. Its source and license are in `Vendor/mediaremote-adapter`.
- Weather data by [Open-Meteo.com](https://open-meteo.com) (CC BY 4.0).

## License

[MIT](LICENSE)
