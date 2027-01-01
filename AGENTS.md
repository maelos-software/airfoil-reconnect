# Airfoil Reconnect

A macOS menu bar app in Swift that reconnects Sonos rooms which Airfoil has connected over AirPlay
but which never start playing. It is for people who play to several Sonos rooms with Airfoil. The
README explains the fault and the rules for when a room counts as stuck.

## Commands

```bash
./test.sh                                 # compile and run the tests
./build.sh                                # build ".build/Airfoil Reconnect.app"
shellcheck *.sh Icon/*.sh && plutil -lint *.plist
```

Before you call a change finished, run all three.

The built app has two modes without a menu, which read the rooms and change nothing. Run its binary,
`.build/Airfoil Reconnect.app/Contents/MacOS/airfoil-reconnect`, with one of these. macOS may ask the
user whether your terminal may use the local network.

- `--status` prints the state of the connected rooms and exits.
- `--dry-run` prints which rooms it would reconnect. It runs until it is stopped, so start it in the
  background or with a time limit.

## Real speakers and Airfoil

Someone may be listening on the machine you work on.

- Try changes with `./test.sh`, `--status` and `--dry-run`.
- Ask the user before you run `./install.sh`, open the app, or connect or disconnect a speaker. Never
  disconnect a room that is playing.
- Never launch or quit Airfoil.
- `./release.sh` uploads the app to Apple, `./release.sh --publish` creates a public release and
  `./update-tap.sh` changes the public Homebrew tap. Run them only when the user asks for it.

## How this project works

- `RoomTracker` decides from the readings which session failed to start, and `RetryStep` how long to
  wait between attempts. `Reconnector` runs the disconnect and the connect. `Overview` holds what the
  menu says. They take the time and the state of the Mac from the caller, so they can be tested.
  `Watcher` connects them to the real Airfoil and speakers, and `StatusMenu` draws the menu. Those two
  have no tests, so put new decisions in the others.
- Once `Reconnector` has asked for a disconnect, the room must end up connected or with a connect
  sent, whatever fails. Only Airfoil quitting ends that duty.
- Only a session that was never seen playing may be reconnected. A room the user paused or stopped
  stays as it is.
- An unreadable reply is nil, never "stopped" and never an empty source.
- Address Apple events to Airfoil's process id. An event addressed by name launches Airfoil after it
  has quit.
- Use only frameworks that come with macOS, and keep the menu a plain `NSMenu` without windows. The one
  dialog confirms hiding the icon, because the user has to know how to get it back.
- `test.sh` lists the source files it compiles. Add a new testable file there, and call its test
  function in `Tests/TestMain.swift`.
- Use made-up MAC addresses, room names and IP addresses in tests and docs.
- The app runs on macOS 14.4 and later. The compiler doesn't notice an SF Symbol that is newer than
  that, and the menu bar item vanishes without an image, so `MenuBarIcon` draws its own.
- `docs/menu-light.png` and `docs/menu-dark.png` show the menu with made-up rooms. Take new ones when
  the menu changes, on GitHub's page colors `#ffffff` and `#0d1117`.
- After changing `Icon/AppIcon.svg`, run `Icon/make-icns.sh` and keep `MenuBarIcon` in line with it.
- For a release, raise both version strings in `Info.plist`, push, wait for CI and run `./release.sh`
  with `--publish`. Releases are built and signed on the maintainer's Mac, never in CI. GitHub locks a
  published release, so a mistake needs a new version.
- `release.sh` ends with `update-tap.sh`, which points the cask in maelos-software/homebrew-tap to the new
  release. If only that step fails, run `./update-tap.sh` again.
- Pin every GitHub action to a commit, with its version in a comment, so that Dependabot can update it.
  Run `actionlint` and `zizmor .github` after changing a workflow.

## Shared rules

- Match the existing patterns. Look for a component, helper or convention that already does the
  job before you add one.
- Don't commit, push, merge, deploy or publish unless you were asked to do that step.
- Use Conventional Commits, with an imperative summary and no trailing period.
- Run the project's checks before you call work finished, and say what you didn't run. Don't
  weaken a test or skip a hook to make them pass.
- Test decisions, error paths and anything that would hurt if it broke. There is no coverage
  target.
- Write no comment unless it gives a reason the code can't show, and never the history of the
  change. Public API docs are exempt.
- Never commit secrets or `.env` files.
- Write docs and copy in plain, full sentences. Don't use em dashes, filler or a closing
  recap.
