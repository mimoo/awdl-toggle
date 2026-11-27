# AWDL Toggle

A tiny macOS menu bar app that shows whether AWDL is on and switches it off with one click.

![The AWDL Toggle menu, open from the menu bar](screenshot.png)

## Why

AWDL (Apple Wireless Direct Link) is the peer-to-peer Wi-Fi link behind AirDrop, AirPlay, Sidecar and Universal Control. To keep it running, your Mac's Wi-Fi radio regularly leaves your network's channel. While it's away, your packets wait. On a video call or in a game, you feel that as lag.

Pinging the home router from one MacBook, 100 ms apart, same spot and same network:

| | AWDL on | AWDL off |
|---|---|---|
| Pings slower than 30 ms | 11% | 1% |
| 90th percentile | 33 ms | 7.7 ms |
| 99th percentile | 89 ms | 20 ms |

You can switch AWDL off yourself with `sudo ifconfig awdl0 down`. The catch is that macOS turns it back on whenever something asks for it, like opening the Share menu or a nearby iPhone using Handoff. This app shows you the current state and can keep it off.

## What it does

- **Menu bar icon.** An antenna when AWDL is on, a crossed-out antenna when it's off.
- **Turn Off / Turn On.** Switches it right away.
- **Keep Off Automatically.** Checks every 2 seconds and switches AWDL off again if macOS turned it back on.
- **Turned back on by macOS.** Lists each time that happened, with the app that was in front. Handy for finding out what keeps waking it.
- **Open at Login.** Starts the app when you log in.

While AWDL is off, AirDrop, AirPlay to your Mac, Sidecar, Universal Control and Continuity Camera stop working. Turn it back on when you need them.

## Install

You need macOS 14 or later and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/mimoo/awdl-toggle.git
cd awdl-toggle
./build.sh --install
```

This builds the app, copies it to `~/Applications`, and opens it. There is no prebuilt download. You build it from source, so you can read all of it first. It's one Swift file.

## Permissions

Switching a network interface on or off needs root. The first time you click Turn Off or tick Keep Off, macOS asks for your password once. The app then installs this rule at `/etc/sudoers.d/awdl-toggle`:

```
youruser ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 down, /sbin/ifconfig awdl0 up
```

It allows exactly those two commands without a password, and nothing else. The rule is checked with `visudo` before it's installed.

Reading the status needs no special permissions.

## Uninstall

```sh
./build.sh --uninstall
```

This removes the app, the login item, and the sudoers rule. AWDL stays as it is until macOS or a restart turns it back on.

## Command line

```sh
~/Applications/AWDL\ Toggle.app/Contents/MacOS/AWDLToggle --status
```

Prints whether AWDL is on and whether password-free switching is set up.

## Notes

- Keep Off only works while the app is running, so tick Open at Login if you rely on it.
- `build.sh` signs the app ad hoc. It isn't notarized, but since you build it on your own Mac, macOS doesn't show the unidentified-developer warning.
