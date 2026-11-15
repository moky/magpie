/// Magpie Bridge pipe transport: one shared UDP socket, many connections.
///
/// The library is organised into three layers, re-exported here:
///   * `common` - the magpie_bridge SDK facades (wire format primitives,
///     packet classes and packet factories);
///   * `utils`  - [Config] timing knobs, [Enigma] / [HkdfEnc] (the
///     encrypted handshake), [HkdfSha256] / [registerHmacSha256] and
///     [PayloadMixIn];
///   * `client` - [MagHub], [BridgeLink] / [DirectLink], the
///     [MagPipe] / [BridgePipe] / [DirectPipe] endpoints and the
///     [MagpieDelegate] observer.
///
/// See `docs/protocol.md` for the wire format and `docs/client.md` for
/// the client behaviour.
library magpipe;

export 'common.dart';  // magpie_bridge SDK facades
export 'utils.dart';   // config / coding / crypto helpers
export 'client.dart';  // hub / links / pipes
