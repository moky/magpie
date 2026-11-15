/// Common layer: re-exports the magpie_bridge SDK facades.
///
/// Import this for the shared SDK surface:
///   * `package:magpie_bridge/protocol.dart` - wire-format constants,
///     header calculations, the [Magpie] / [Packet] interfaces and the
///     reserved [Command] values;
///   * `package:magpie_bridge/magpie.dart` - the concrete packet classes
///     ([MessagePacket], [BridgePacket], [DirectPacket],
///     [ReliablePacket]) plus the [BasePacket] delegation base they
///     share;
///   * `package:magpie_bridge/factory.dart` - datagram validation
///     ([MessagePacketFactory]) and the per-kind instruction factories
///     ([BridgePacketFactory], [DirectPacketFactory]).
library;

export 'package:magpie_bridge/protocol.dart';  // wire format primitives
export 'package:magpie_bridge/magpie.dart';    // packet classes
export 'package:magpie_bridge/factory.dart';   // packet factories
