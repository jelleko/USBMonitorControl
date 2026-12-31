# USB Monitor Control for macOS

Native SwiftUI macOS application inspired by `usbmonctl` by Ondrej Zary.

## Requirements

- macOS 13 Ventura or newer
- Xcode 15 or newer (or Swift 5.9 toolchain)
- A USB monitor exposing the USB HID Monitor Control Class

## Open and run

1. Open `Package.swift` in Xcode (`File > Open…`).
2. Select the `USBMonitorControlMac` scheme.
3. Choose **My Mac** and Run.
4. Connect a monitor with USB upstream/data connection and press Refresh.

No third-party packages, Homebrew formulae, kernel extension, or privileged helper are used.

## Features

- Enumerate connected USB HID devices and identify monitor-class devices.
- Inspect HID elements and show INPUT, OUTPUT and FEATURE controls.
- Read values using `IOHIDDeviceGetValue`.
- Write writable values using `IOHIDDeviceSetValue`.
- Vendor-specific control labels for Samsung, EIZO and Apple, plus generic VESA names.
- Activity log and control filtering.

## Important implementation notes

This is a native HID implementation, not a port of Linux `/dev/hiddev` or its ioctl interface. macOS exposes HID elements through IOKit. Devices expose different report descriptors, and some controls may not be readable or writable through the element API. This application deliberately does not claim support for DDC/CI over HDMI/DisplayPort: that is a different protocol/transport from USB HID Monitor Control Class.

The original utility groups controls using Linux hiddev report/field/usage indices. macOS exposes element cookies and report metadata instead; the inspector therefore shows the macOS element representation. The VESA usage ID is used to label the control.

## License

The upstream `usbmonctl` project is GPL-3.0. This derivative is provided under GPL-3.0 as well. See `LICENSE` for the full license text. The original project's author and copyright notices must be retained. This macOS port is a modified work and is not an official release by the upstream author.
