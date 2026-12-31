// airfoil-reconnect: reconnect Sonos rooms that Airfoil has connected but that never start playing.
//
// Usage:
//   airfoil-reconnect            run as a daemon (the LaunchAgent does this)
//   airfoil-reconnect --dry-run  the same, but only log what it would reconnect
//   airfoil-reconnect --status   print the state of the connected rooms, then exit

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments {
case [], ["--dry-run"]:
    let watcher = Watcher(dryRun: !arguments.isEmpty)
    let signals = [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { watcher.stop() } }
        source.resume()
        return source
    }
    Task { await watcher.run() }
    withExtendedLifetime(signals) { RunLoop.main.run() }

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
