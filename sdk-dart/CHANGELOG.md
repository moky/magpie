## 1.0.0

- Optional direct packet attachment: `DirectPacketFactory.parse` accepts a
  32-byte attachment tail and returns a `ReliablePacket`; `DirectPacket`
  supports signing via the inherited `sign()`.
- Example: `example/main.dart` covers the full SDK surface (bridge/direct
  packets, signing, validation) for the pub.dev Example tab.
- Documentation: resolved all dartdoc warnings; README updated to the
  restructured example and the v1.0.0 feature set.

## 0.3.2

- Human-readable: the `HumanReadablePacket` mixin renders every packet
  as a one-line dump via `toString`.

## 0.3.1

- Pluggable MAC: the `MacGenerator` interface and `HmacSha256` facade
  extracted into `x.dart` (renamed from `utils.dart`).

## 0.3.0

- Required payload: the factory methods take a non-nullable
  `Uint8List payload` instead of an optional nullable one.

## 0.2.0

- Message Packets: the wire-format protocol layer (constants, the
  `Magpie` / `Packet` interfaces, `Command` values) plus
  `MessagePacket` / `ReliablePacket` (sign/verify) and the packet
  factory.

## 0.1.0

- Initial version.
