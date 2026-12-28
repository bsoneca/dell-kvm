# Dell KVM for two Macs

## Install with Homebrew

Requires Apple silicon and macOS 13 or later.

```sh
brew install --cask bsoneca/tap/dell-kvm
open -a "Dell KVM"
```

The app is ad hoc signed, not notarized. macOS may block the first launch.

## Menu bar app

Click the display icon to select a layout, or press Control–Option–1 (HDMI), Control–Option–2 (Thunderbolt), or Control–Option–3 (split). Only registered shortcuts appear. Install the app on both Macs if the keyboard follows the monitor. The checkmark reflects the monitor's selection, not the presence of a video signal.

To build from source, run `make app` and open `build/Dell KVM.app`. The app bundles the controller and m1ddc.

## Direct monitor controls

Run `./kvm studio` for HDMI, `./kvm macbook` for Thunderbolt, or `./kvm split` for both. `./kvm toggle` switches between split and full screen while preserving the current primary input. Use HDMI first if you want the Studio on the left. These commands control video, not network input. The Dell's USB assignments determine whether its hub follows video. Eject attached storage first and keep the joystick available if a source is asleep or disconnected.

## Network KVM (preview)

Install the preview on both Macs. For existing Homebrew installations, quit Dell KVM and run `brew update && brew upgrade --cask bsoneca/tap/dell-kvm`.

Connect the keyboard and mouse directly to the HDMI Mac. Connect both Macs to the Dell and the same trusted LAN. Quit other input sharing tools. Start in split view so both menus are visible.

1. Open **Network KVM → Set Up** on both Macs. Allow Accessibility and Local Network when prompted. The HDMI Mac may also need Input Monitoring and a restart of the app.
2. Choose **Share from HDMI**. Enter the private, single-session code on the Thunderbolt Mac and click **Join**. This grants the HDMI Mac control of the other Mac. Only pair computers you trust.
3. Cross the divider to move input without changing video. In HDMI full screen, cross the right edge to switch to Thunderbolt. Cross back or press Escape to return. Use the HDMI Mac to change layouts.

The keyboard icon indicates remote control. Disconnect from either menu to end the encrypted session. Pair again after disconnection, sleep or lock. The app doesn't share the clipboard or stream video. If the monitor doesn't follow, use the Dell joystick to select HDMI.

`make test` uses a simulated monitor and never writes to the real display.

With [Spectron](https://github.com/bsoneca/spectron) on your PATH, run `zsh -f spectron/check.zsh` to check the model and compare it with an encrypted loopback session and simulated display changes. This doesn't test macOS input capture or two physical Macs.
