# Airfoil Reconnect

A small macOS menu bar app that reconnects Sonos rooms which
[Airfoil](https://rogueamoeba.com/airfoil/) has connected but which never start playing.

## The problem

When Airfoil sends audio to several Sonos rooms at once, some rooms accept the AirPlay connection
and receive the whole audio stream but stay silent. Airfoil shows them as connected. Turning the
room off and on again in Airfoil fixes it. This was seen with Airfoil 5.13.1, macOS 27.3.1 and
Sonos firmware 98.1. The cause is unknown, so the app works around the fault and doesn't fix it.

A Sonos speaker says over its local HTTP interface (port 1400) what it is doing. A healthy room
reports `PLAYING` about a second after Airfoil connects. A stuck room reports `STOPPED` with
nothing loaded for as long as it is left alone.

## Install

You need Airfoil for Mac on macOS 14.4 or later. The app has been tested with Airfoil 5.13.1 on
macOS 27.3.1.

Download the zip from the [latest release](https://github.com/rmk40/airfoil-reconnect/releases/latest),
unpack it, move Airfoil Reconnect to your Applications folder and open it.

To build it yourself, you need Xcode or the Command Line Tools with a compiler that supports
Swift 6.

```bash
git clone https://github.com/rmk40/airfoil-reconnect.git
cd airfoil-reconnect
./install.sh
```

This builds the app, installs it to `/Applications` and starts it. Run it again after changing the
source.

### Permissions

macOS asks two questions when the app starts. The second one waits until Airfoil is running.

> Allow “Airfoil Reconnect” to find devices on local networks?

Click **Allow** so the app can ask the speakers what they are doing. Speakers on the same network
as the Mac can't be reached without it.

> “Airfoil Reconnect.app” wants access to control “Airfoil.app”. Allowing control will provide access
> to documents and data in “Airfoil.app”, and to perform actions within that app.

Click **Allow** so the app can turn a stuck room off and on again. Without it the app only logs
stuck rooms.

You can change both answers in System Settings > Privacy & Security, under Local Network and under
Automation.

## The menu

The top line says what the app is doing, followed by the last room it fixed and every connected
Sonos room with its state. The icon shows an exclamation mark when a permission is missing. It is
dimmed when Airfoil isn't running or reconnecting is turned off.

- **Reconnect Stuck Rooms** turns the reconnecting off and on. While it is off, stuck rooms are only
  logged.
- **Open at Login** starts the app when you log in. It is on after the first start.
- **Show Log** opens `~/Library/Logs/airfoil-reconnect/airfoil-reconnect.log`.

## How it works

While Airfoil runs, the app lists Airfoil's AirPlay connections every one or two seconds and asks
each newly connected room for its state until the room plays. While Airfoil isn't running it only
waits for macOS to report that Airfoil has started.

A room counts as stuck when all of this is true.

- The app has watched the connection for at least 8 seconds.
- The room has not been seen playing Airfoil's stream on this connection.
- The last three answers were `STOPPED`. A room that can't be reached or is in any other state is
  never stuck.
- The room isn't holding Airfoil's stream (it would have started and been stopped since) and isn't
  following another room.

The app then checks that Airfoil still shows the room as connected, disconnects it, waits 3 seconds
and connects it again. Stuck rooms are handled one at a time. If Airfoil doesn't connect the room,
the app asks again every 10 seconds for up to 30 seconds. If you quit the app in the middle of this,
it finishes the reconnect first.

Once a room has played, the app leaves that connection alone. Pausing, stopping the room in the
Sonos app or starting another source there never triggers a reconnect.

After three reconnects in a row without playing, the app gives up on the room. The room gets its
three attempts back as soon as it plays or when Airfoil restarts. The limit also covers a room that
is silent for a harmless reason, for example because the music was paused when it connected.

## The log

The log has a line for each event and nothing in between. Counting the `stuck` lines against the
`playing` lines shows how often the fault happens.

| Line                                         | Meaning                                                                       |
| -------------------------------------------- | ----------------------------------------------------------------------------- |
| `playing, 1 s after it connected`            | The room started. Without a time, it was connected before the app started.    |
| `stuck, connected but not playing after 8 s` | A failed start. The same line or the next one says what the app did.          |
| `reconnected (attempt 1 of 3)`               | Airfoil connected the room again. A `playing` line follows if that helped.    |
| `gave up after 3 failed attempts`            | The room is left alone until it plays or Airfoil restarts.                    |
| `not reconnected`                            | Nothing was changed. The line gives the reason.                               |
| `turned off in the meantime`                 | Airfoil no longer had the room connected, so nothing was changed.             |
| `made no new connection`                     | The reconnect had no effect. The room is probably still silent.               |
| `did not connect it again`                   | The room may be off. Turn it on in Airfoil if it is.                          |
| `Airfoil quit during the reconnect`          | Nothing more was done, and Airfoil was not started again.                     |
| `stopped after it had started`               | The room holds Airfoil's stream but is stopped, so it is left alone.          |
| `follows another room`                       | The room is grouped under another one in the Sonos app, so it is left alone.  |
| `no answer`                                  | The speaker can't be reached. The Local Network permission may be missing.    |

## Uninstall

Turn off **Open at Login**, choose **Quit** and move Airfoil Reconnect from Applications to the
Trash. The log stays in `~/Library/Logs/airfoil-reconnect`.

## Limitations

- When the app starts while Airfoil is already playing, it can't know what happened before. It may
  then reconnect a room you had stopped in the Sonos app, up to three times.
- Only IPv4 connections are seen.

## Development

```bash
./test.sh                                                                    # run the tests
./build.sh                                                                   # build the app in .build/
".build/Airfoil Reconnect.app/Contents/MacOS/airfoil-reconnect" --status     # what each connected room reports
".build/Airfoil Reconnect.app/Contents/MacOS/airfoil-reconnect" --dry-run    # print what it would reconnect
```

The tests cover the decisions, the reconnect sequence, the menu's wording and the parsing of Sonos
replies. They use fakes, so they never contact Airfoil or a speaker. `--dry-run` runs without a menu
until you press Ctrl-C. An installed copy keeps reconnecting rooms while it runs. macOS may ask
whether your terminal may use the local network.

`./release.sh` builds the app for Apple silicon and Intel, signs it with the maintainer's Developer
ID and has Apple notarize it. `./release.sh --publish` also uploads it as a GitHub release for the
version in `Info.plist`.

## License

[MIT](LICENSE). This project is not affiliated with Rogue Amoeba or Sonos.
