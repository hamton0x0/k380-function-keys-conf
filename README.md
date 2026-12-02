# k380-function-keys-conf
MacOS app to make function keys default on Logitech k380 bluetooth keyboard

## Instalation

1. Install `hidapi` library
```shell
brew install hidapi
```
2. Build this app
```
# suitable for apple silicon mac
./build_Apple_Silicon.sh

# suitable for intel chip mac (same build; brew --prefix finds the right one)
./build_Intel.sh
```
The build also copies hidapi's dylib next to `k380` and re-signs the binary, so
`hidapi` is only needed while building — Homebrew can remove it afterwards.

3. Run it as root (Note that you might be asked to give permissions for terminal app to access input device)
```
sudo ./k380 -f on
```

## Linux

Build a native Linux binary with the `hidapi-hidraw` backend:

```sh
# Arch: sudo pacman -S hidapi
# Debian/Ubuntu: sudo apt install libhidapi-dev
# Fedora: sudo dnf install hidapi-devel
./build_Linux.sh
sudo ./k380-linux -f on
```

`build_Linux.sh` writes `./k380-linux` (ELF) and never overwrites the tracked
macOS `./k380` binary, so one checkout can serve both systems. To expose the
same `k380` command as on macOS, see
[TROUBLESHOOTING.md](./TROUBLESHOOTING.md).

## Troubleshooting

### `unable to open device` (TCC Input Monitoring)

If running `k380` prints `unable to open device` even though the keyboard is
connected, macOS is blocking the HID open — `sudo` does **not** help, because
the permission is tied to the terminal app, not to root. Grant the terminal
**Input Monitoring** permission (System Settings → Privacy & Security → Input
Monitoring), then fully quit and relaunch it. See [AGENTS.md](./AGENTS.md)
for the full diagnosis.

### dyld: Library not loaded (hidapi)

The build script bundles hidapi next to the binary, so `k380` does **not** need
Homebrew's `hidapi` at runtime. The binary loads
`@executable_path/libhidapi.0.dylib`, which is committed in this repository —
keep `k380` and `libhidapi.0.dylib` in the same directory.

If you see:

```
dyld[...]: Library not loaded: @executable_path/libhidapi.0.dylib
  Referenced from: .../k380
```

the dylib was not copied along with the binary. Copy it back, or rebuild:

```shell
./build_Apple_Silicon.sh
```

A binary built before bundling still points at
`/opt/homebrew/opt/hidapi/lib/libhidapi.0.dylib` and fails the same way once
`brew autoremove` removes the orphaned formula. Reinstalling `brew install
hidapi` fixes it temporarily; rebuilding makes it permanent. See
[AGENTS.md](./AGENTS.md) for details.

## Automatic mode

To run `k380 -f on` automatically every time the keyboard reconnects, see
[AUTO_CONNECT.md](./AUTO_CONNECT.md).

## Based on
https://github.com/jergusg/k380-function-keys-conf
