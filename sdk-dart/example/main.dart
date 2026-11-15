/*
 * Copyright (c) 2026, Albert Moky. All rights reserved.
 * Use of this source code is governed by a MIT-style license
 * that can be found in the LICENSE file.
 */
// Round-trip demo for the Magpie Bridge SDK (rendered on the pub.dev
// "Example" tab).
//
// Run with: dart run example/main.dart
//
// Exercises packet building, packing, parsing, HMAC signing / verification
// and malformed-datagram rejections, printing one line per step.
// The hmac.dart / human.dart helpers register the MAC implementation and
// pretty-print packets.
import 'dart:typed_data';
import 'package:magpie_bridge/magpie_bridge.dart';

import 'coding.dart';
import 'hmac.dart';
import 'human.dart';

void main() {
  registerHmacSha256();

  final bridge = BridgePacketFactory();
  final direct = DirectPacketFactory();

  // 1. Handshake: SYN? asks the server for a bridge id (round-trip)
  final payload = UTF8.encode('{"time":123.45}');
  final syn = bridge.syn(payload, source: 12345);
  final synWire = syn.pack();
  print('SYN? hLen=${syn.headerLength} wireLen=${synWire.length}');
  var parsed = bridge.parse(synWire);
  assert(parsed != null, 'parse SYN? failed');
  print('  -> command=${commandName(parsed!.command)} source=${parsed.source} payloadLen=${parsed.payload.length}');

  // 2. Ordinary data (command stays 0, C=0) and its human-readable dump
  final data = Uint8List.fromList([1, 2, 3, 4, 5]);
  final pkt = bridge.data(data, target: 100, source: 200, sn: 42);
  final dataWire = pkt.pack();
  print('DATA hLen=${pkt.headerLength} wireLen=${dataWire.length}');
  parsed = bridge.parse(dataWire);
  assert(parsed != null);
  print('  -> ${parsed!.toHumanReadableString()}');

  // 2b. Fragmented transfer: count > 1 makes E=2, carrying index/count
  final frag = bridge.data(data, target: 100, source: 200, sn: 43, index: 2, count: 5);
  parsed = bridge.parse(frag.pack());
  assert(parsed != null && parsed.ext == 2 && parsed.index == 2 && parsed.count == 5);
  print('  -> fragmented: ${parsed!.toHumanReadableString()}');

  // 3. COPY acknowledgement echoes sn/index/count (A=1)
  final copy = bridge.copy(Uint8List(0), pkt);
  parsed = bridge.parse(copy.pack());
  assert(parsed != null && parsed.ack == 1);
  print('COPY ack: ack=${parsed!.ack} sn=${parsed.sn}');

  // 4. Signed bridge packet: header + payload + 32-byte HMAC tag
  final secret = Uint8List.fromList(List.filled(32, 7));
  final ping = bridge.ping(payload, source: 123);
  final signed = ping.sign(secret);
  final signedWire = signed.pack();
  print('PING signed wireLen=${signedWire.length} (expect ${ping.headerLength + ping.payloadLength + 32})');
  parsed = bridge.parse(signedWire);
  assert(parsed is ReliablePacket);
  final rp = parsed as ReliablePacket;
  print('  -> verify(good)=${rp.verify(secret)} verify(bad)=${rp.verify(Uint8List(32))}');

  // 4b. Secret rotation: re-signing replaces the attachment in one call
  final rotated = rp.sign(Uint8List.fromList(List.filled(32, 9)));
  assert(rotated.verify(Uint8List.fromList(List.filled(32, 9))));
  print('  -> re-sign: verify(new)=${rotated.verify(Uint8List.fromList(List.filled(32, 9)))} verify(old)=${rotated.verify(secret)}');

  // 5. Direct (B=0) packets: peer-to-peer, no bids
  final d = direct.data(Uint8List.fromList([9, 9, 9]), sn: 7, index: 0, count: 1);
  print('Direct hLen=${d.headerLength} wireLen=${d.pack().length}');
  parsed = direct.parse(d.pack());
  assert(parsed is DirectPacket);
  print('  -> sn=${parsed!.sn} hasBid=${parsed.bid}');

  // 5b. Since v1.0.0 a direct packet can be signed as well: the parser
  //     accepts the 32-byte tail and yields a ReliablePacket
  final dsig = direct.ping(payload).sign(secret);
  parsed = direct.parse(dsig.pack());
  assert(parsed is ReliablePacket);
  print('  -> direct signed: verify=${(parsed as ReliablePacket).verify(secret)}');

  // 6. Strict validation: too short / bad magic / wrong attachment tail
  assert(bridge.parse(Uint8List(4)) == null); // < fixed 8-byte prefix
  final badMagic = Uint8List.fromList(synWire);
  badMagic[0] = 0x00; // break the magic code
  assert(bridge.parse(badMagic) == null);
  final badTail = Uint8List(dataWire.length + 4);
  badTail.setRange(0, dataWire.length, dataWire); // tail=4: neither 0 nor 32
  assert(bridge.parse(badTail) == null);
  print('bad packets: OK');

  print('\nAll round-trip checks passed.');
}
