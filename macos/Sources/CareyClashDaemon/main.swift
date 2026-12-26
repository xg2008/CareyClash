import Foundation
import Darwin
import CareyClashShared

// Ignore SIGPIPE so closed client sockets never crash the daemon
signal(SIGPIPE, SIG_IGN)

let settings = SettingsStore.load()
let engine = DaemonEngine()
let server = DaemonServer(engine: engine, port: settings.servicePort)

let sigSourceTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
let sigSourceInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

let shutdownHandler: () -> Void = {
    server.stop()
    engine.stop()
    exit(0)
}
sigSourceTerm.setEventHandler(handler: shutdownHandler)
sigSourceInt.setEventHandler(handler: shutdownHandler)
sigSourceTerm.resume()
sigSourceInt.resume()

do {
    try server.start()
    engine.start()
    dispatchMain()
} catch {
    fputs("[CareyClashDaemon] Fatal startup error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
