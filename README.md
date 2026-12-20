# Matte Desk

A menu bar app that lays a subtle, paper-like texture over the whole screen to cut glare.
Needs macOS 13 or later. It asks for no permissions and never connects to the internet.

## Premium shouldn't cost a thing.

Beautiful, calm software usually lives behind a paywall: a subscription, a trial, an "unlock Pro" button. We think that's backwards.

**We want premium things to be free. So here you go.**

Matte Desk is free and open source, forever. No subscriptions, no trials, no ads, no tracking, no account. Twenty hand-tuned textures, live controls, and a screen that's easier on your eyes. All of it, for everyone.

Take it. Use it. Fork it. Make it better, and pass it on.

## Declaration

I had a problem of my own, and building this app was my idea for solving it. Claude, Anthropic's AI, coded it. So yeah.

## Install

`zsh build.sh` builds the app and installs it to `~/Applications/MatteDesk.app`. To put it on
another Mac, unzip `MatteDesk.zip` there and drag the app to Applications.

**First launch on another Mac:** the app isn't notarized by Apple, so macOS may block it.
Right-click the app, choose **Open**, then **Open** again. If there is no Open button, go to
System Settings > Privacy & Security and click **Open Anyway**. The Mac that built the app doesn't
need this step.

## Use

Click the sheet icon in the menu bar. If macOS has hidden it, open Matte Desk again from Finder
or Spotlight and the controls appear. **Option+Shift+M** turns the texture on or off anywhere.

- **Looks**: one-click presets and an intensity slider.
- **Texture**: 20 textures, with intensity (separate for Dark Mode), relief and grain size.
- **Color**: paper color, desk lamp warmth and soft edges.
- **Rules**: pause, schedule, apps to turn off for, launch at login, and quit.

Double-click a slider's label to reset it.

The texture is really on the screen, so it also appears in screenshots and screen sharing.
Turn it off first if that matters.

## Develop

Needs only the Command Line Tools (`xcode-select --install`).

| Command | What it does |
| --- | --- |
| `zsh build.sh` | Build, package, sign, zip, install (`--no-install` skips the last step) |
| `.build/release/MatteDesk --self-test` | Generation time, cache, seams, alpha, rules, settings |
| `.build/release/MatteDesk --live-test` | Runs the real app on screen for about 15 seconds |
| `.build/release/MatteDesk --render-sheet out.png` | All textures over white and black |
| `.build/release/MatteDesk --snapshot-ui dir` | Every tab in light and dark |
| `zsh scripts/verify_port.sh` | Compares every tile with the JavaScript engine |

None of these touch your saved settings. Textures are cached in `~/Library/Caches/MatteDesk`;
deleting that folder is safe. After changing a recipe, raise `version` in `TextureStore`.

The overlay stays still during Space swipes because `FixedSpace.swift` uses private macOS calls;
no public setting does this. If a macOS update removes them, the app still works, but the texture
slides away during swipes. These calls also rule out the Mac App Store.

## Uninstall

Turn off Launch at login, quit, and delete `~/Applications/MatteDesk.app`.
<!-- 
## Special thanks

Special thanks to [@aayushkharel01](https://github.com/aayushkharel01) for his support in making this happen. -->

## Contributing

Pull requests, new textures and ideas are welcome. Open an issue or send a PR.

## License

[MIT](LICENSE). Do whatever you like, just keep the copyright notice.
