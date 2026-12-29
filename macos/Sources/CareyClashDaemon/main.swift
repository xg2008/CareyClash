import Foundation
import Darwin
import CareyClashShared

// Ignore SIGPIPE so closed client sockets never crash the daemon
signal(SIGPIPE, SIG_IGN)

let settings = SettingsStore.load()
let engine = DaemonEngine()
let server = DaemonServer(engine: engine, port: settings.servicePort)

let emergency = EmergencyListeners(engine)
let remoteMcp = RemoteMcpListeners(engine)
let refresh = DispatchSource.makeTimerSource(queue: .main)
refresh.schedule(deadline: .now(), repeating: 5)
refresh.setEventHandler {
    emergency.refresh()
    remoteMcp.refresh()
}

let sigSourceTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
let sigSourceInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

let shutdownHandler: () -> Void = {
    refresh.cancel()
    remoteMcp.stop()
    emergency.stop()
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
    refresh.resume()
    dispatchMain()
} catch {
    fputs("[CareyClashDaemon] Fatal startup error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
