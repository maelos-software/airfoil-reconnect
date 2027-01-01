<p align="center">
  <img src="Icon/AppIcon.svg" width="144" alt="App icon, two dots that grow into sound bars">
</p>

<h1 align="center">Airfoil Reconnect</h1>

<p align="center">
  <b><a href="https://rogueamoeba.com/airfoil/">Airfoil</a> says your Sonos speaker is connected, but there's no sound.</b><br>
  This little Mac app notices and reconnects it until the music plays.
</p>

<p align="center">
  <a href="https://github.com/maelos-software/airfoil-reconnect/releases/latest"><b>Download for Mac</b></a> · free and open source
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/menu-dark.png">
    <img src="docs/menu-light.png" width="568" alt="The menu while it reconnects a room called Patio, and afterwards, when it says that Patio was fixed and all four rooms are playing">
  </picture>
</p>

You pick a few Sonos rooms in Airfoil and start the music. Most of them play, but the kitchen stays
silent, even though Airfoil shows it as connected. So you turn the kitchen off and on again in Airfoil,
sometimes more than once, until it finally plays.

Airfoil Reconnect does that for you.

- **It notices by itself.** A room that is still silent about ten seconds after it connects gets
  reconnected.
- **It keeps trying** until the room plays, however long that takes.
- **It leaves everything else alone.** Your other rooms keep playing, and a room you pause or stop
  yourself stays that way.
- **You set it up once.** It lives in your menu bar and opens when you log in.

<sub>Airfoil Reconnect is an independent project. It is not made by or associated with Rogue Amoeba, the
makers of Airfoil, or Sonos. See the [disclaimer](#disclaimer).</sub>

## Install

You need Airfoil, a Mac with macOS 14.4 or later and Sonos speakers that support AirPlay.

1. Download the zip from the
   [latest release](https://github.com/maelos-software/airfoil-reconnect/releases/latest) and unpack it.
2. Move Airfoil Reconnect to your Applications folder and open it.
3. Click **Allow** on both questions that macOS asks. The second one comes once Airfoil is running.

| macOS asks                                                         | Why the app needs it                              |
| ------------------------------------------------------------------ | ------------------------------------------------- |
| Allow “Airfoil Reconnect” to find devices on local networks?       | To ask your speakers whether they are playing     |
| “Airfoil Reconnect.app” wants access to control “Airfoil.app”.     | To turn a silent room off and on again            |

You can change both answers in System Settings > Privacy & Security, under Local Network and under
Automation.

With [Homebrew](https://brew.sh), these commands replace the first two steps. Homebrew asks for the
`trust` line because the app isn't in its own catalog. Open the app from your Applications folder
afterwards.

```bash
brew tap maelos-software/tap
brew trust --cask maelos-software/tap/airfoil-reconnect
brew install --cask airfoil-reconnect
```

**If a speaker never plays anything from Airfoil,** update its firmware in the Sonos app first. Rogue
Amoeba describes
[a Sonos firmware bug from late 2024](https://rogueamoeba.com/support/knowledgebase/?showArticle=Airfoil-Sonos)
that newer firmware may fix.

## The menu

The top line says what the app is doing, followed by the last room it fixed and every connected
Sonos room with its state. The icon shows an exclamation mark when a permission is missing. It is
dimmed when Airfoil isn't running or reconnecting is turned off.

- **Reconnect Stuck Rooms** turns the reconnecting off and on. While it is off, stuck rooms are only
  logged.
- **Retry Forever** keeps trying until a stuck room plays. While it is off, the app gives up on a room
  after 20 attempts, about five minutes, until the room plays or Airfoil restarts.
- **Open at Login** starts the app when you log in. It is on after the first start.
- **Show Log** opens `~/Library/Logs/airfoil-reconnect/airfoil-reconnect.log`.
- **Hide Menu Bar Icon** hides the icon while the app keeps running. To bring it back, open Airfoil
  Reconnect from your Applications folder. It also comes back when a permission is missing.

## How it works

When Airfoil sends audio to several Sonos speakers at once, some of them accept the AirPlay connection
and receive the whole audio stream but never start playing. This was seen with Airfoil 5.13.1, macOS
27.3.1 and Sonos firmware 98.1. The cause is unknown, so the app works around the fault and doesn't fix
it.

A Sonos speaker says over its local HTTP interface (port 1400) what it is doing. A healthy room
reports `PLAYING` about a second after Airfoil connects. A stuck room reports `STOPPED` with
nothing loaded for as long as it is left alone.

While Airfoil runs, the app lists Airfoil's AirPlay connections every one or two seconds and asks
each newly connected room for its state until the room plays. While Airfoil isn't running it only
waits for macOS to report that Airfoil has started.

A room counts as stuck when all of this is true.

- The app has watched the connection for at least 8 seconds. Connections that the app itself opened get
  the times in the table below.
- The room has not been seen playing Airfoil's stream on this connection.
- The last three answers were `STOPPED`. A room that can't be reached or is in any other state is
  never stuck.
- The room isn't holding Airfoil's stream (it would have started and been stopped since) and isn't
  following another room.

The app then checks that Airfoil still shows the room as connected, disconnects it, waits and connects
it again. If the room is still silent, it tries again.

| Attempt     | Starts after the room was silent for | Leaves the room off for |
| ----------- | ------------------------------------ | ----------------------- |
| 1           | 8 seconds                            | 3 seconds               |
| 2 to 5      | 3 seconds                            | 3 seconds               |
| 6 to 20     | 5 seconds                            | 10 seconds              |
| 21 and more | 50 seconds                           | 10 seconds              |

The first 20 attempts take about five minutes. After that there is one about every minute.

Stuck rooms are handled one at a time, starting with the one that has had the fewest attempts. If
Airfoil doesn't connect the room, the app asks again every 10 seconds for up to 30 seconds. If you
quit the app in the middle of this, it finishes the reconnect first.

Once a room has played, the app leaves that connection alone. Pausing, stopping the room in the
Sonos app or starting another source there never triggers a reconnect.

The count starts over once the room plays or Airfoil restarts. To stop this for one room, turn it off
in Airfoil while the menu shows it as "Retrying". A room you turn off during the short pause between
disconnect and connect comes back on.

## The log

The log has a line for each event and nothing in between. Counting the `stuck` lines against the
`playing` lines shows how often the fault happens.

| Line                                         | Meaning                                                                       |
| -------------------------------------------- | ----------------------------------------------------------------------------- |
| `playing, 1 s after it connected`            | The room started. Without a time, it was connected before the app started.    |
| `stuck, connected but not playing after 8 s` | A failed start. The same line or the next one says what the app did.          |
| `reconnected (attempt 1)`                    | Airfoil connected the room again. A `playing` line follows if that helped.    |
| `still stuck after 20 attempts`              | From here on, only one attempt an hour is logged.                             |
| `gave up after 20 failed attempts`           | Retry Forever is off. The room is left alone until it plays or Airfoil restarts. |
| `not reconnected`                            | Nothing was changed. The line gives the reason.                               |
| `turned off in the meantime`                 | Airfoil no longer had the room connected, so nothing was changed.             |
| `turned on again before the app did it`      | You connected the room yourself while the app had it off.                     |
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
  then start a room that you had stopped in the Sonos app.
- A room that connects while the music is paused may look stuck. The app then keeps reconnecting it until
  something plays. Turn the room off in Airfoil if that bothers you.
- Only Sonos speakers that Airfoil reaches over AirPlay are checked. The app never touches other
  speakers, because it can't ask them whether they are playing.
- Only IPv4 connections are seen.

## Development

To build the app yourself, you need Xcode or the Command Line Tools with a compiler that supports
Swift 6. This builds it, installs it to `/Applications` and starts it. Run `./install.sh` again after
changing the source.

```bash
git clone https://github.com/maelos-software/airfoil-reconnect.git
cd airfoil-reconnect
./install.sh
```

These are the other commands.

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

## Disclaimer

This is an independent project, not an official Airfoil product. It is not made, endorsed or supported
by Rogue Amoeba or Sonos, and neither company is associated with it. Airfoil is a trademark of Rogue
Amoeba Software, Inc. Sonos is a trademark of Sonos, Inc. Both names are used here only to say what the
app works with. Please don't ask Rogue Amoeba for help with this app.

## License

[MIT](LICENSE)
