/// Client layer: the hub, links and pipes of the pipe transport.
///
/// Import this for:
///   * [MagHub] - binds one shared UDP socket and multiplexes every
///     connection registered on it;
///   * [BridgeLink] / [DirectLink] - the connection to the relay server
///     (B=1, with the three-way handshake, heartbeat and permits) or
///     directly to a peer (B=0, stateless);
///   * [MagPipe] / [BridgePipe] / [DirectPipe] - the send/receive
///     endpoints backed by the links;
///   * [MagpieDelegate] - observes every packet received through the
///     links.
library;

export 'src/base.dart';    // MagPipe / MagLink / MagpieDelegate
export 'src/link.dart';    // BaseLink
export 'src/hub.dart';     // MagHub
export 'src/pipe.dart';    // DirectPipe / BridgePipe
export 'src/bridge.dart';  // BridgeLink
export 'src/direct.dart';  // DirectLink
