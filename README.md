# Dell KVM for two Macs

## Install with Homebrew

Requires Apple silicon and macOS 13 or later.

```sh
brew install --cask bsoneca/tap/dell-kvm
open -a "Dell KVM"
```

The app is ad hoc signed, not notarized. macOS may block the first launch.

## Menu bar app

Press **Control–Option–Space** to switch Macs. In full screen it switches the Dell’s input. With Network KVM connected, keyboard and mouse control follow. In split screen the shortcut switches control without changing the layout and requires Network KVM.

Click the display icon to select a layout, or press Control–Option–1 (HDMI), Control–Option–2 (Thunderbolt), or Control–Option–3 (split). Only registered shortcuts appear. Install the app on both Macs if the keyboard follows the monitor. The checkmark reflects the monitor's selection, not the presence of a video signal.

To build from source, run `make app` and open `build/Dell KVM.app`. The app bundles the controller and m1ddc.

## Direct monitor controls

Run `./kvm studio` for HDMI, `./kvm macbook` for Thunderbolt, or `./kvm split` for both. `./kvm toggle` switches between split and full screen while preserving the current primary input. Use HDMI first if you want the Studio on the left. These commands control video, not network input. The Dell's USB assignments determine whether its hub follows video. Eject attached storage first and keep the joystick available if a source is asleep or disconnected.

## Network KVM (preview)

Custom pairing requires this build on both Macs. For Preview 2 compatibility, choose **Generated** and use the nine words from the HDMI Mac. Preview 1 cannot pair with either mode.

Connect both Macs to the Dell and the same trusted LAN. Use either Mac’s own keyboard, mouse or trackpad. Quit other input sharing tools. Start in split view so both menus are visible.

1. Open **Network KVM → Set Up** on both Macs. Allow Accessibility, Input Monitoring and Local Network when prompted. Reopen the app if needed.
2. In **Custom**, enter the same word or PIN on both Macs. Spaces and hyphens are interchangeable and capitalization doesn't matter. Don't reuse a password. Choose **Start on HDMI**, then **Join on Thunderbolt** within three minutes. Compare the six digits and click **Numbers match** on both Macs within a minute. Cancel if they differ. Both Macs can now control each other.
3. From either Mac’s half of the Dell, move across the divider. Hold Option while crossing to reach an adjacent laptop display instead. In full screen, cross the right edge from HDMI or the left edge from Thunderbolt to switch video too.
4. Cross back with the same pointer or press Escape on either keyboard to return control. In split view, you can also pick up the other Mac’s mouse or trackpad and cross the divider to switch which Mac drives the session. Release held keys and mouse buttons first.

The keyboard icon indicates remote control. Disconnect from either menu to end the encrypted session. Pair again after disconnection, sleep or lock. The app doesn't share the clipboard or stream video. If the monitor doesn't follow, use the Dell joystick to select HDMI.

`make test` uses a simulated monitor and never writes to the real display.

With [Spectron](https://github.com/bsoneca/spectron) on your PATH, run `zsh -f spectron/check.zsh` to check the model and compare it with an encrypted loopback session and simulated display changes. This doesn't test macOS input capture or two physical Macs.
