# AGENTS.md

## Project

macOS command-line app that makes the function keys default on a Logitech K380
Bluetooth keyboard. It talks to the device through
[hidapi](https://github.com/libusb/hidapi).

## Build

```shell
# Apple Silicon (arm64)
./build_Apple_Silicon.sh

# Intel (x86_64)
./build_Intel.sh
```

Both scripts compile `k380_conf.c` into `k380`.

## Run

```shell
sudo ./k380 -f on    # enable direct F-keys
sudo ./k380 -f off   # disable
```

Root is required to access the HID device, and the terminal app needs macOS
**Input Monitoring** permission — see the Troubleshooting section below.

## Troubleshooting

### `unable to open device` — TCC Input Monitoring permission

Symptom: the keyboard is connected (visible in Bluetooth settings and in
`system_profiler SPBluetoothDataType`), but running `k380` (even with `sudo`)
prints:

```
unable to open device
```

This comes from `hid_open()` returning NULL in `k380_conf.c:130`. It does **not**
mean the device is missing — it means macOS blocked the HID open with TCC.

**Root cause:** on macOS, hidapi can *enumerate* HID devices without any
permission, but *opening* one (needed for `hid_write`) requires the responsible
process to hold the **Input Monitoring** (kTCCServiceListenEvent) permission.
The permission is attributed to the **terminal app** that spawns `k380`, not to
root — so `sudo` does not help. A verified diagnostic (2026-10, macOS 27 /
Darwin 27): with a probe program, `hid_enumerate(0x046d, 0xb342)` listed all 5
HID interfaces while `hid_open(0x046d, 0xb342, NULL)` still returned NULL until
Input Monitoring was granted to the terminal app (e.g. `tern`, iTerm, Terminal).

**Fix:**

1. System Settings → Privacy & Security → **Input Monitoring**
2. Add the terminal app you run `k380` from (and enable its toggle). If a stale
   entry exists for the same app (e.g. after the app was moved or rebuilt),
   remove it and re-add it.
3. **Fully quit and relaunch** the terminal — TCC grants only take effect after
   the app restarts.

**Quick diagnosis** (distinguishes "device missing" from "permission denied"):
build a probe that calls `hid_enumerate()` first. If it lists the K380
(`usage_page=0xff00` interfaces are the vendor/config endpoints) but `hid_open()`
fails, it is TCC, not connectivity. If `hid_enumerate()` lists nothing, the
keyboard is not connected or the VID/PID does not match `0x046d`/`0xb342`.

## Important: hidapi is linked dynamically

Both build scripts link against the Homebrew `hidapi` **dylib**, not a static
library:

- `build_Apple_Silicon.sh` -> `/opt/homebrew/lib/libhidapi.dylib`
- `build_Intel.sh` -> `/usr/local/lib/libhidapi.dylib`

The linker records hidapi's install name (for example
`/opt/homebrew/opt/hidapi/lib/libhidapi.0.dylib`) inside the `k380` binary, so
**`hidapi` must remain installed at runtime**. Confirm the recorded path with:

```shell
otool -L k380
```

If hidapi is missing, running `k380` fails with a dyld abort:

```
dyld[...]: Library not loaded: /opt/homebrew/opt/hidapi/lib/libhidapi.0.dylib
  Referenced from: .../k380
  Reason: tried: '/opt/homebrew/opt/hidapi/lib/libhidapi.0.dylib' (no such file)
```

This usually happens because nothing in Homebrew depends on `hidapi` — the
binary is built by hand, so Homebrew does not track it — and `brew autoremove` /
cleanup treats the library as an orphan and removes it. Fix:

```shell
brew install hidapi
```

To keep it from being removed again, either pin it:

```shell
brew pin hidapi
```

or make the binary self-contained by copying the dylib next to it and rewriting
the load path:

```shell
cp /opt/homebrew/opt/hidapi/lib/libhidapi.0.dylib .
install_name_tool -change /opt/homebrew/opt/hidapi/lib/libhidapi.0.dylib \
  @executable_path/libhidapi.0.dylib k380
```

Note the Homebrew keg ships only `.dylib`, no `.a`, so static linking is not an
option when building against the installed package.

## Linux

```shell
./build_Linux.sh          # builds ./k380-linux (ELF, hidapi-hidraw)
sudo ./k380-linux -f on   # flip the top row to F1-F12
```

The tracked `./k380` is the macOS (Mach-O arm64) artifact; do not overwrite it
on Linux. See [TROUBLESHOOTING.md](./TROUBLESHOOTING.md) for the dotfiles
`k380` alias and the Linux "command not found" diagnosis.

## Based on

https://github.com/jergusg/k380-function-keys-conf
