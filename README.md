# AdderBar

A small macOS menu bar app for the Razer DeathAdder V2 Pro. It changes DPI, buttons, macros and the
logo light over the cable, the 2.4 GHz receiver or Bluetooth.

Settings are written to the mouse itself, so they keep working when AdderBar isn't running.

## Use it

[Build it](#build-it) first; that puts AdderBar in Applications. Open it from there, then click the mouse
icon in the menu bar for DPI and light, or **Settings…** for everything else. If the menu bar is too full
to show the icon, open the app again to get its window.

macOS asks for one permission per kind of connection:

| Connection | Permission |
| --- | --- |
| Cable or 2.4 GHz | Input Monitoring |
| Bluetooth | Bluetooth |

AdderBar only sends settings. It doesn't record what you type or click, except the keys you press
while recording a shortcut or a macro.

## Limits

- **Spectrum, Ultrafast is the mouse's own wave effect.** With a single light it shows as a very quick color
  cycle. It's saved in the mouse and runs without AdderBar.
- **Glitch, Party, Police, Lightning, Heartbeat and Candle are played by AdderBar.** The mouse can't do them
  alone, so they run while AdderBar is open and use more battery. They never write to the mouse's memory,
  rest after a minute without the pointer moving, and give way to the saved effect when you quit.
- **Macros play on the cable and 2.4 GHz only.** Over Bluetooth the mouse accepts a macro on a button
  but sends nothing when it's pressed. Shortcuts, media keys, clicks and DPI do work over Bluetooth.
- **Macros are copied to the mouse on the cable or 2.4 GHz.** A macro made on Bluetooth is kept on the
  Mac and copied the next time you use one of those.
- **Polling rate** can't be changed on Bluetooth.
- Keys are stored by their position on a US keyboard.
- The app isn't notarized by Apple. On another Mac, macOS will ask before opening it.

## What has been tested

One DeathAdder V2 Pro with firmware 2.05, on macOS 27 with Apple silicon.

- **Bluetooth:** DPI, several button remaps, light effects and brightness, checked on the real mouse.
- **2.4 GHz:** connecting, copying a macro and playing it. Changing other settings, and the newer light
  effects, are only covered by the automated tests.
- **Cable:** only covered by the automated tests.

Other Razer mice aren't supported. AdderBar ignores them.

## Build it

Needs macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`). Full Xcode isn't needed.
In this folder, run:

```bash
./build.sh install
```

That replaces the copy in Applications. Without `install` it leaves `AdderBar.app` in this folder.

```bash
./test.sh
```

macOS may ask for the permissions again after a rebuild, because the app's signature changes. If a
switch in System Settings is on but AdderBar still asks, remove it from that list and add it again.

## Credits

Made by yung bae. Built with Claude (Opus 5.6) by Anthropic.

Thanks to [OpenRazer](https://github.com/openrazer/openrazer),
[razerqdhid](https://github.com/geezmolycos/razerqdhid) by geezmolycos and
[OpenSnek](https://github.com/gh123man/OpenSnek) by gh123man for documenting the protocols.

AdderBar is an independent project. It isn't made, endorsed or supported by Razer.

## License

[MIT](LICENSE)
