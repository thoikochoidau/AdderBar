<img src="Packaging/icon.svg" width="128" alt="App icon: a white laptop with an adder on its screen">

# macOS Razer DeathAdder Revival

An unofficial macOS menu bar app for the Razer DeathAdder V2 Pro. It changes DPI, buttons, macros and the
logo light over the cable, the 2.4 GHz receiver or Bluetooth.

Settings are written to the mouse itself, so they keep working when the app isn't running.

## Get it

1. Download the zip from the [latest release](../../releases/latest)
   and double-click it.
2. Move the app to your Applications folder and open it.
3. macOS will say it can't verify the app, because it isn't notarized by Apple. Click **Done**, go to
   System Settings → Privacy & Security, scroll down and click **Open Anyway**. On macOS 14, Control-click
   the app and choose **Open** instead. You only do this once per version.

This app was called AdderBar up to version 1.2. If you have that one, quit it and delete it first. Your
settings and macros carry over.

It needs macOS 14 or later, on Apple silicon or Intel. If you'd rather not trust a download,
[build it yourself](#build-it).

## Use it

Click the mouse icon in the menu bar for DPI and light, or **Settings…** for everything else. If the menu
bar is too full to show the icon, open the app again to get its window.

macOS asks for one permission per kind of connection:

| Connection | Permission |
| --- | --- |
| Cable or 2.4 GHz | Input Monitoring |
| Bluetooth | Bluetooth |

The app only sends settings. It doesn't record what you type or click, except the keys you press
while recording a shortcut or a macro.

## Limits

- **Spectrum, Ultrafast is the mouse's own wave effect.** With a single light it shows as a very quick color
  cycle. It's saved in the mouse and runs without the app.
- **Glitch, Party, Police, Lightning, Heartbeat and Candle are played by the app.** The mouse can't do them
  alone, so they run while the app is open and use more battery. They never write to the mouse's memory,
  rest after a minute without the pointer moving, and give way to the saved effect when you quit.
- **Macros play on the cable and 2.4 GHz only.** Over Bluetooth the mouse accepts a macro on a button
  but sends nothing when it's pressed. Shortcuts, media keys, clicks and DPI do work over Bluetooth.
- **Macros are copied to the mouse on the cable or 2.4 GHz.** A macro made on Bluetooth is kept on the
  Mac and copied the next time you use one of those.
- **Polling rate** can't be changed on Bluetooth.
- Keys are stored by their position on a US keyboard.

## What has been tested

One DeathAdder V2 Pro with firmware 2.05, on macOS 27 with Apple silicon.

- **Bluetooth:** DPI, several button remaps, light effects and brightness, checked on the real mouse.
- **2.4 GHz:** connecting, copying a macro and playing it. Changing other settings, and the newer light
  effects, are only covered by the automated tests.
- **Cable:** only covered by the automated tests.
- **Intel Macs:** the download includes an Intel version, but it hasn't been run on one.

Other Razer mice aren't supported. The app ignores them.

## Build it

Needs macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`). Full Xcode isn't needed.
In this folder, run:

```bash
./build.sh install
```

That replaces the copy in Applications. Without `install` it leaves the app in this folder, and
with `zip` it makes the download for both kinds of Mac.

```bash
./test.sh
```

macOS may ask for the permissions again after a rebuild, because the app's signature changes. If a
switch in System Settings is on but the app still asks, remove it from that list and add it again.

## Credits

Made by yung bae. Built with Claude (Opus 5.6) by Anthropic.

Thanks to [OpenRazer](https://github.com/openrazer/openrazer),
[razerqdhid](https://github.com/geezmolycos/razerqdhid) by geezmolycos and
[OpenSnek](https://github.com/gh123man/OpenSnek) by gh123man for documenting the protocols.

This is an unofficial, independent project. It isn't made, endorsed or supported by Razer. Razer and
DeathAdder are trademarks of Razer Inc.; the names are here only to say which mouse the app is for. The
adder in the icon is an original drawing, not Razer's logo.

## License

[MIT](LICENSE)
