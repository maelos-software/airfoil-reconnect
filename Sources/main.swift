// Airfoil Reconnect: reconnects Sonos rooms that Airfoil has connected but that never start playing.
//
// Usage:
//   airfoil-reconnect            run in the menu bar
//   airfoil-reconnect --dry-run  watch without a menu, and only print what it would reconnect
//   airfoil-reconnect --status   print the state of the connected rooms, then exit

import AppKit

setvbuf(stdout, nil, _IOLBF, 0)

switch Array(CommandLine.arguments.dropFirst()) {
case []:
    logToFile()
    let watcher = Watcher(dryRun: false)
    let statusMenu = StatusMenu(watcher)
    let app = NSApplication.shared
    app.delegate = statusMenu
    // Goes through the delegate, which lets a reconnect finish first. Called straight from the main
    // queue, terminate would block that queue and with it the reconnect it waits for.
    let signals = [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            RunLoop.main.perform { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } }
        }
        source.resume()
        return source
    }

    if !UserDefaults.standard.bool(forKey: "hasLaunched") {
        UserDefaults.standard.set(true, forKey: "hasLaunched")
        StatusMenu.setLoginItem(true)
    }
    Task { await watcher.run() }
    withExtendedLifetime((statusMenu, signals)) { app.run() }

case ["--dry-run"]:
    Task { await Watcher(dryRun: true).run() }
    RunLoop.main.run()

case ["--status"]:
    Task {
        await Watcher.printStatus()
        exit(0)
    }
    RunLoop.main.run()

default:
    FileHandle.standardError.write(Data("usage: airfoil-reconnect [--dry-run | --status]\n".utf8))
    exit(2)
}
