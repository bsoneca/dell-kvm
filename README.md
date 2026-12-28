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

## Direct monitor controls (no Deskflow needed)

Run `./kvm studio` for HDMI, `./kvm macbook` for Thunderbolt, or `./kvm split` for both. `./kvm toggle` switches between split and full screen while preserving the current primary input. Use HDMI first if you want the Studio on the left. These commands control video, not network input. The Dell's USB assignments determine whether its hub follows video. Eject attached storage first and keep the joystick available if a source is asleep or disconnected.

## Optional network input sharing

Deskflow shares the keyboard and mouse over the LAN. Each Mac tells the U4025QW to change video when the pointer leaves it in full screen. In picture-by-picture (PBP), only focus changes. This prototype needs two Apple silicon Macs and one U4025QW. The second Mac and physical switching still need testing.

## Pair in split view first

1. Keep both Macs on the LAN independently of the monitor's USB hub. Connect the keyboard and receiver directly to the HDMI Mac so the Dell can't disconnect them when video changes. Eject any drives attached to the monitor before switching. Quit DDPM on both Macs.
2. Put this directory on each Mac. Run `make` in it with Xcode Command Line Tools installed to build the pinned [m1ddc](https://github.com/waydabber/m1ddc).
3. Run `./kvm status` on HDMI. With `main=17 secondary=25` and `layout=0`, run `./kvm toggle` to request the default split (36). Confirm HDMI is on the left and Thunderbolt on the right. Run `./kvm toggle` again to return to full screen. To override the default, select a split with the joystick and run `./kvm learn` on HDMI.
4. Install [Deskflow 1.27](https://github.com/deskflow/deskflow/releases/tag/v1.27.0) on both Macs. Grant the requested macOS input permissions. Use HDMI as server, Thunderbolt as client, arranged left to right with their actual Deskflow names. Keep TLS on and verify the peer fingerprints before trusting. Leave clipboard sharing off unless you want to share copied content. Check that the pointer and typing work in both directions before adding commands.
5. In Deskflow settings enable the **exit command** on each Mac. Use the absolute path printed by `pwd` in place of `/path/to/dell-kvm`. Deskflow doesn't expand `~`. Leave enter commands disabled.

   - HDMI: `/path/to/dell-kvm/kvm leave hdmi`
   - Thunderbolt: `/path/to/dell-kvm/kvm leave tb`

6. Bind a macOS Shortcut (Run Shell Script) to `/path/to/dell-kvm/kvm toggle`. Set a short switch delay on the Deskflow server to prevent accidental crossings. Optionally bind Deskflow's `switchToNextScreen()` to a separate hotkey.

## Check the first switch

From split view with focus on HDMI, toggle to full screen. Cross right, wait for Thunderbolt video, then cross left to return. Toggle back to split and confirm neither picture changes when crossing. If focus changes but video doesn't, stop typing, use the joystick to select HDMI, disable the exit commands and check `./kvm status` on each active input. A successful DDC write alone doesn't prove the monitor changed. Deskflow can also issue exit commands outside pointer crossings, for example during session changes.

`make test` uses a simulated monitor and never writes to the real display.
