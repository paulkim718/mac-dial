# Mac Dial

macOS support for the Surface Dial. The surface dial can be paired with macOS but any input results in invalid mouse inputs on macOS. This app reads the raw data from the dial and translates them to correct mouse and media inputs for macOS.

## Building

Make sure to clone the hidapi submodule and build the library using the build_hidapi.sh script. Note: This app depends on a hidapi fork, check the submodule to see what changed. App should then build with XCode.

You can find universal builds of the app under "releases". Note that these builds can be outdated.

## Usage

The app will continously try to open any Surface Dial connected to the computer and then process input controls. You will need to pair and connect the device as any other bluetooth device.

The app currently supports two modes:
* Scroll mode: Turning the dial will result in scrolling. Pressing the dial is interpreteded as a mouse click at the current cursor position.
* Playback mode: Turning the dial controls the system volume of your mac. Pressing the dial plays / pauses any current playback while a double click sends the "next" media action.

To change mode, click the Mac Dial icon in the system menu bar.

If you want to app to run at startup you will need to add it yourself to the "login items" for your user.

## Improvements

* More input modes
* Change input mode using the dial itself
* ~~Smarter device discovery (currently tries to open the dial every 50 ms)~~

## Building (this fork)

No cmake or submodules needed: hidapi's macOS source is included in `MacDial/hidapi/` and compiled into the app.
Open `MacDial.xcodeproj` in Xcode and press Cmd+B (or run `./build.sh`). The app is ad-hoc signed ("Sign to Run Locally"), so no Apple developer team is required. Minimum macOS: 13.0.

## Lightroom mode (this fork)

Works with both **Lightroom** (cloud / App Store) and **Lightroom Classic**. Select **Lightroom mode** from the menu bar icon, open the Edit panel, and **hover the pointer over a slider**:

| Dial action | Sent to Lightroom | Effect |
|---|---|---|
| Turn | Option + Up / Down arrow | Nudge the slider under the pointer |
| Turn fast (if "Fast spin = large steps" is on) | Shift + arrow | Bigger steps |
| Turn with "Option + arrow" off | Up / Down arrow | Plain arrow keys |
| Hold + turn | moves the pointer | Hop to the slider above / below |
| Click | `\` | Toggle Before/After |

When Lightroom is not frontmost, the dial behaves like Scroll mode, so you can leave Lightroom mode on.
If hold + turn hops too far or not far enough, set the slider spacing in points, e.g.
`defaults write com.andreasjhkarlsson.MacDial lightroomRowSpacing 30`, then restart Mac Dial.

The menu also shows the live **input rate** (HID reports per second, peak, and shortest gap between reports).
