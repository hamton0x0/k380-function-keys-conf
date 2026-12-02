# Automatic F-key mode on every Bluetooth reconnect (macOS)

`k380` switches the K380 top row between media keys and F1–F12, but the keyboard
does not keep that setting across every Bluetooth reconnect. macOS also has no
built-in "device connected" hook. This guide adds a small background watcher that
re-applies `k380 -f on` whenever the keyboard reconnects, so the command no
longer has to be typed by hand.

Tested on macOS 27.2.1 (Darwin 27.2.0) with the Logitech K380
(vendor `0x046d`, product `0xb342`). Replace `wangxiaoguang` in the paths below
with your own user name.

## How it works

- `k380-watch` is a small C daemon. Every 3 seconds it asks `ioreg` for HID
  devices and looks for `"Product" = "Keyboard K380"`.
- On a disconnected → connected transition it runs `k380 -f on`, retrying for up
  to about 30 seconds while the HID interface comes up.
- A LaunchAgent (`com.gavin.k380-watch`) starts the daemon at login and keeps it
  alive. Logs go to `~/Library/Logs/k380-watch.log`.
- Opening the HID device needs **both** root and macOS **Input Monitoring**.
  Input Monitoring is checked against the *responsible process* — here the
  watcher, not the terminal or the `k380` binary — so the watcher must be the
  process granted in System Settings. The watcher first tries an unprivileged
  run and then falls back to a narrowly scoped passwordless `sudo` rule.

## Files

| Path | Purpose |
| --- | --- |
| `~/.local/bin/k380-watch` | Compiled watcher daemon |
| `~/Library/LaunchAgents/com.gavin.k380-watch.plist` | LaunchAgent that runs it |
| `/etc/sudoers.d/k380` | Passwordless rule for exactly `k380 -f on` |
| `~/Library/Logs/k380-watch.log` | Runtime log |

## Installation

### 1. Build `k380`

Follow the main [README](README.md) first and confirm the manual command works:

```sh
sudo ./k380 -f on
```

### 2. Build the watcher

Save this as `k380-watch.c` (a copy also lives in the dotfiles `k380` package):

```c
/*
 * k380-watch: re-apply the Logitech K380 F-key mode when the keyboard connects.
 *
 * The K380 does not persist the "top row sends F1-F12" setting across every
 * Bluetooth reconnect, so `k380 -f on` has to run again each time. macOS has no
 * built-in "device connected" hook, so this small daemon polls for the HID
 * device and applies the setting on every disconnected -> connected transition.
 *
 * Usage: k380-watch [path-to-k380]
 */
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define POLL_SECONDS 3
#define APPLY_RETRIES 15
#define APPLY_RETRY_SECONDS 2
#define PRODUCT_MARKER "\"Product\" = \"Keyboard K380\""

extern char **environ;

static void logmsg(const char *fmt, ...)
{
	char ts[32];
	time_t now = time(NULL);
	struct tm tm;

	localtime_r(&now, &tm);
	strftime(ts, sizeof ts, "%Y-%m-%d %H:%M:%S", &tm);

	printf("%s ", ts);

	va_list ap;
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);

	putchar('\n');
	fflush(stdout);
}

/* Returns 1 when the K380 HID interface is present in the I/O registry. */
static int k380_connected(void)
{
	FILE *fp = popen("/usr/sbin/ioreg -r -c IOHIDDevice -d 1 2>/dev/null", "r");
	char line[4096];
	int found = 0;

	if (!fp)
		return 0;

	while (!found && fgets(line, sizeof line, fp))
		found = strstr(line, PRODUCT_MARKER) != NULL;

	pclose(fp);
	return found;
}

/* Runs argv without a shell, discarding its output. Returns its exit code. */
static int run_quiet(char *const argv[])
{
	posix_spawn_file_actions_t fa;
	pid_t pid;
	int status = 0;
	int rc;

	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
	posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

	rc = posix_spawn(&pid, argv[0], &fa, NULL, argv, environ);
	posix_spawn_file_actions_destroy(&fa);
	if (rc != 0)
		return -1;

	while (waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR)
			return -1;
	}

	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

/* Prefer the unprivileged path (needs Input Monitoring), fall back to the
 * NOPASSWD sudoers rule. */
static int apply_fkeys(const char *bin)
{
	char *direct[] = { (char *)bin, "-f", "on", NULL };
	char *via_sudo[] = { "/usr/bin/sudo", "-n", (char *)bin, "-f", "on", NULL };

	if (run_quiet(direct) == 0) {
		logmsg("applied F-key mode (user)");
		return 0;
	}

	if (run_quiet(via_sudo) == 0) {
		logmsg("applied F-key mode (sudo)");
		return 0;
	}

	return -1;
}

static void apply_with_retry(const char *bin)
{
	int i;

	for (i = 0; i < APPLY_RETRIES; i++) {
		if (apply_fkeys(bin) == 0)
			return;
		if (i + 1 < APPLY_RETRIES)
			sleep(APPLY_RETRY_SECONDS);
	}

	logmsg("failed to apply F-key mode: grant Input Monitoring to this binary"
	       " (and check the sudoers rule)");
}

int main(int argc, char **argv)
{
	char bin[1024];
	const char *home;
	int connected_prev = 0;

	setvbuf(stdout, NULL, _IOLBF, 0);

	if (argc > 1) {
		snprintf(bin, sizeof bin, "%s", argv[1]);
	} else {
		home = getenv("HOME");
		snprintf(bin, sizeof bin, "%s/IdeaProjects/k380-function-keys-conf/k380",
			 home ? home : "");
	}

	if (access(bin, X_OK) != 0) {
		logmsg("k380 binary is not executable: %s", bin);
		return 1;
	}

	logmsg("started (k380=%s)", bin);

	for (;;) {
		int connected_now = k380_connected();

		if (connected_now && !connected_prev) {
			logmsg("K380 connected");
			apply_with_retry(bin);
		} else if (!connected_now && connected_prev) {
			logmsg("K380 disconnected");
		}

		connected_prev = connected_now;
		sleep(POLL_SECONDS);
	}
}
```

Compile it to `~/.local/bin`, with a stable ad-hoc identifier so the Input
Monitoring entry is easy to recognise:

```sh
mkdir -p ~/.local/bin
clang -O2 -Wall -Wextra -o ~/.local/bin/k380-watch k380-watch.c
codesign --force --sign - --identifier com.gavin.k380-watch ~/.local/bin/k380-watch
```

> Do this **once**, before granting Input Monitoring. Rebuilding changes the
> ad-hoc cdhash and invalidates the grant (see Troubleshooting).

### 3. Install the LaunchAgent

Save as `~/Library/LaunchAgents/com.gavin.k380-watch.plist`. The two program
arguments are the watcher and the `k380` binary; update both paths if yours
differ.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.gavin.k380-watch</string>

    <key>ProgramArguments</key>
    <array>
        <string>/Users/wangxiaoguang/.local/bin/k380-watch</string>
        <string>/Users/wangxiaoguang/IdeaProjects/k380-function-keys-conf/k380</string>
    </array>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <true/>

    <key>ThrottleInterval</key>
    <integer>10</integer>

    <key>ProcessType</key>
    <string>Background</string>

    <key>StandardOutPath</key>
    <string>/Users/wangxiaoguang/Library/Logs/k380-watch.log</string>

    <key>StandardErrorPath</key>
    <string>/Users/wangxiaoguang/Library/Logs/k380-watch.err.log</string>
</dict>
</plist>
```

### 4. Grant Input Monitoring

1. Open **System Settings → Privacy & Security → Input Monitoring**:

   ```sh
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
   ```

2. Add `/Users/wangxiaoguang/.local/bin/k380-watch` with `+`
   (`Cmd+Shift+G` accepts a pasted path) and enable its toggle.
3. If an entry for this file already exists but was created before a rebuild,
   remove it with `−` and add the current binary again.

This permission applies to the watcher process and is inherited by the `k380`
child it spawns.

### 5. Install the passwordless sudo rule

Opening the HID device still requires root in practice. The watcher's
`sudo -n` call needs a rule; keep it limited to this one binary and this exact
argument list:

```sh
cat > /tmp/sudoers-k380 <<'EOF'
wangxiaoguang ALL=(root) NOPASSWD: /Users/wangxiaoguang/IdeaProjects/k380-function-keys-conf/k380 -f on
EOF
sudo visudo -cf /tmp/sudoers-k380
sudo install -m 0440 /tmp/sudoers-k380 /etc/sudoers.d/k380
```

> Security note: `k380` lives in a directory the user can write to, so this rule
> is effectively passwordless root for anyone who can replace that binary. Keep
> the rule pinned to `-f on` and remove it if the watcher turns out to work
> unprivileged on your system (the log then says `applied F-key mode (user)`).

### 6. Load and start

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.gavin.k380-watch.plist
```

If the job was loaded before, restart it instead:

```sh
launchctl kickstart -k gui/$(id -u)/com.gavin.k380-watch
```

## Verify

```sh
tail -f ~/Library/Logs/k380-watch.log
```

With the keyboard connected you should see an immediate apply:

```
2026-12-02 21:41:36 started (k380=/Users/wangxiaoguang/IdeaProjects/k380-function-keys-conf/k380)
2026-12-02 21:41:37 K380 connected
2026-12-02 21:43:10 applied F-key mode (sudo)
```

Then turn the keyboard off and on (or switch Easy-Switch channels away and
back). The log should show another `K380 disconnected` / `K380 connected` pair
followed by `applied F-key mode`.

## Troubleshooting

### `unable to open device` in the log

The watcher reached `k380`, but the HID open was refused. Check both:

- the watcher binary is enabled in **Input Monitoring** (System Settings);
- `/etc/sudoers.d/k380` exists and matches the exact binary path.

To see the TCC decision, use the full path to `log` (zsh has its own `log`
builtin):

```sh
/usr/bin/log show --style compact --last 10m --info --debug \
  --predicate 'subsystem == "com.apple.TCC"' | grep k380-watch
```

A working chain names the watcher as the responsible process:

```
AttributionChain: responsible={... identifier=com.gavin.k380-watch ...},
                  requesting={... binary_path=.../k380}
```

### `Failed to match existing code requirement ... status: -67050`

The Input Monitoring entry no longer matches the binary. This happens whenever
`k380-watch` is recompiled or re-signed, because TCC stores the ad-hoc cdhash:

```sh
codesign -dvvv ~/.local/bin/k380-watch   # note CDHash
```

`tccutil reset ListenEvent` cannot fix this for a non-bundled binary (it only
accepts bundle identifiers). Remove the entry in **Input Monitoring** and add
the current binary again, then:

```sh
launchctl kickstart -k gui/$(id -u)/com.gavin.k380-watch
```

### Nothing in the log

```sh
launchctl print gui/$(id -u)/com.gavin.k380-watch
```

Check that the job is `running` and that both paths in `ProgramArguments`
exist. A missing or non-executable `k380` makes the watcher exit immediately
(launchd then restarts it every 10 seconds).

### The daemon never detects the keyboard

Confirm the product string used by `k380_connected()`:

```sh
ioreg -r -c IOHIDDevice -d 1 | grep '"Product"'
```

If the name differs, adjust `PRODUCT_MARKER` in `k380-watch.c`. The watcher
looks for the HID node, which is what matters for `k380`; a device that is
paired but not connected will not match.

## Uninstall

```sh
launchctl bootout gui/$(id -u)/com.gavin.k380-watch
rm ~/Library/LaunchAgents/com.gavin.k380-watch.plist
rm ~/.local/bin/k380-watch
sudo rm /etc/sudoers.d/k380
```

Also remove `k380-watch` from **Input Monitoring**. The manual `k380` alias and
`sudo ./k380 -f on` keep working.
