# airfoil-reconnect

A small macOS background helper that reconnects Sonos rooms which
[Airfoil](https://rogueamoeba.com/airfoil/) has connected but which never start playing.

## The problem

When Airfoil sends audio to several Sonos rooms at once, some rooms accept the AirPlay connection
and receive the whole audio stream but stay silent. Airfoil shows them as connected. Turning the
room off and on again in Airfoil fixes it. This was seen with Airfoil 5.13.1, macOS 27.3.1 and
Sonos firmware 98.1. The cause is unknown, so the helper works around the fault and doesn't fix it.

A Sonos speaker says over its local HTTP interface (port 1400) what it is doing. A healthy room
reports `PLAYING` about a second after Airfoil connects. A stuck room reports `STOPPED` with
nothing loaded for as long as it is left alone.

## Requirements

- **The Sonos speakers have to be on a different subnet from the Mac**, such as a separate VLAN
  behind a router. The helper skips speakers on the Mac's own subnet (see
  [Limitations](#limitations)).
- Airfoil for Mac. The helper has been tested with Airfoil 5.13.1 on macOS 27.3.1.
- A compiler that supports Swift 6, from Xcode or the Command Line Tools. The helper has been built
  with Swift 6.4.

## How it works

The helper runs as a LaunchAgent in your login session. While Airfoil isn't running it only waits
for macOS to report that Airfoil has started. While Airfoil runs, it lists Airfoil's AirPlay
connections every one or two seconds and asks each newly connected room for its state until the
room plays.

A room counts as stuck when all of this is true.

- The helper has watched the connection for at least 8 seconds.
- The room has not been seen playing on this connection.
- The last three answers were `STOPPED`. A room that can't be reached or is in any other state is
  never stuck.
- The room isn't holding Airfoil's stream (it would have started and been stopped since) and isn't
  following another room.

It then checks that Airfoil still shows the room as connected, disconnects it, waits 3 seconds and
connects it again. Stuck rooms are handled one at a time. If Airfoil doesn't connect the room, the
helper asks again every 10 seconds for up to 30 seconds. If the helper is told to stop in the
middle of this, it finishes the reconnect before it exits.

Once a room has played, the helper leaves that connection alone. Pausing, stopping the room in the
Sonos app or starting another source there never triggers a reconnect.

After three reconnects in a row without playing, the helper gives up on the room. The room gets its
three attempts back as soon as it plays or when Airfoil restarts. The limit also covers a room that
is silent for a harmless reason, for example because the music was paused when it connected.

## Install

```bash
git clone https://github.com/rmk40/airfoil-reconnect.git
cd airfoil-reconnect
./install.sh
```

This compiles the helper with `swiftc`, installs it to `~/.local/bin/airfoil-reconnect`, writes
`~/Library/LaunchAgents/local.airfoil-reconnect.plist` and loads it. Run it again after changing
the source. It reloads the running copy.

macOS then asks once for permission, as soon as Airfoil is running.

> “airfoil-reconnect” wants access to control “Airfoil”. Allowing control will provide access to
> documents and data in “Airfoil”, and to perform actions within that app.

Click **Allow**. Without it the helper only logs stuck rooms. To change the answer later, open
System Settings > Privacy & Security > Automation. macOS ties the permission to the exact binary,
so it can ask again after the source has changed. Installing unchanged source keeps the
permission.

## Check that it works

These commands assume that `~/.local/bin` is in your `PATH`.

```bash
airfoil-reconnect --status    # what each connected room reports right now
airfoil-reconnect --dry-run   # watch like the real helper, but only log what it would reconnect
tail -f ~/Library/Logs/airfoil-reconnect/airfoil-reconnect.log
```

`--dry-run` runs until you press Ctrl-C and reads Airfoil's speaker list, so macOS may ask whether
your terminal may control Airfoil.

## The log

The log has a line for each event and nothing in between. Counting the `stuck` lines against the
`playing` lines shows how often the fault happens.

| Line                                             | Meaning                                                                       |
| ------------------------------------------------ | ----------------------------------------------------------------------------- |
| `playing, 1 s after it connected`                | The room started. Without a time, it was connected before the helper started. |
| `stuck, connected but not playing after 8 s`     | A failed start. The next line says what the helper did.                       |
| `reconnected (attempt 1 of 3)`                   | Airfoil connected the room again. A `playing` line follows if that helped.    |
| `gave up after 3 failed attempts`                | The room is left alone until it plays or Airfoil restarts.                    |
| `not reconnected`                                | Nothing was changed. The line gives the reason.                               |
| `turned off in the meantime`                     | Airfoil no longer had the room connected, so nothing was changed.             |
| `made no new connection`                         | The reconnect had no effect. The room is probably still silent.               |
| `did not connect it again`                       | The room may be off. Turn it on in Airfoil if it is.                          |
| `Airfoil quit during the reconnect`              | Nothing more was done, and Airfoil was not started again.                     |
| `stopped after it had started`                   | The room holds Airfoil's stream but is stopped, so it is left alone.          |
| `follows another room`                           | The room is grouped under another one in the Sonos app, so it is left alone.  |
| `on this Mac's own network, not checked`         | See Limitations.                                                              |
| `macOS does not allow this helper`               | Turn it on in System Settings > Privacy & Security > Automation.              |

## Uninstall

```bash
./uninstall.sh
```

This unloads the LaunchAgent and removes the binary and plist. The log directory is kept.

## Limitations

- When the helper starts while Airfoil is already playing, it can't know what happened before. A
  room you had stopped in the Sonos app may then be reconnected once.
- Speakers on the Mac's own subnet are not checked, because macOS would ask for a second
  permission (Local Network) before the helper could contact them. macOS doesn't ask for speakers
  that are reached through a router. For a skipped speaker the helper logs
  `on this Mac's own network, not checked`.
- Only IPv4 connections are seen.

## Tests

```bash
./test.sh
```

The tests cover the decisions, the reconnect sequence and the parsing of Sonos replies. They use
fakes, so they never contact Airfoil or a speaker.

## License

[MIT](LICENSE). This project is not affiliated with Rogue Amoeba or Sonos.
