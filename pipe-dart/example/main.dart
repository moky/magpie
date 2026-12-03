// Magpie Bridge pipe transport - minimal usage example.
//
// Start the relay server (see the server project) on 127.0.0.1:9527,
// then run:
//
//   dart run example/main.dart
//
// The flow follows docs/client.md: hub -> bridge handshake -> permits
// -> data exchange. The peer's bid is announced out-of-band here; the
// direct mode (B=0) connects to the peer's endpoint without the relay.
//
// DemoBridgeLink shows the application-level FAIL policy: restart the
// demo server mid-run and watch the link recover.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:magpipe/magpipe.dart';

/// the app's delegate: observes every packet received through the links
class PacketPrinter implements MagpieDelegate {
  @override
  void onPacketReceived(Packet packet, MagPipe? pipe, MagLink link) {
    // a message from the peer (A=0, D=1): print the payload
    if (packet.ack == 0 && packet.dsn == 1 && packet.payload.isNotEmpty) {
      print('<< ${utf8.decode(packet.payload, allowMalformed: true)}');
    } else {
      print('<< ${packet.runtimeType} (${packet.payloadLength}B)');
    }
  }
  @override
  void onPacketSent(Magpie packet, MagPipe? pipe, MagLink link) {}
  @override
  void onPacketFailed(Magpie packet, MagPipe? pipe, MagLink link) {}
  @override
  void onUnknownPeer(Uint8List data, SocketAddress remote) {
    // most likely a peer's direct-connect "SYN?": the app decides
    // whether to dial (hub.connect(remote)) or ignore
    print('<< ${data.length}B from unknown peer $remote');
  }
}

/// The app's FAIL policy: the "connection unconfirmed" FAIL (unsigned,
/// payload holding only 'src-command') says the server lost my record -
/// re-send my own "ACK!" while it may still heal (idempotent, 1/s), and
/// re-handshake when the resends stop working (docs/client.md §4.3).
/// Restart the demo server mid-run to watch it in action.
class DemoBridgeLink extends BridgeLink {
  Magpie? _lastAck;
  DateTime? _lastResend;
  int _ackFails = 0;

  DemoBridgeLink(super._factory, super.socket, super.remoteAddress,
      {required super.enigma, required super.config,
       required super.delegate});

  /// the "ACK!" is my proof of registration: keep the exact bytes
  @override
  bool sendPacket(Magpie packet, {bool encryptedMode = true}) {
    if (packet.command == Command.ACK) {
      _lastAck = packet;
    }
    return super.sendPacket(packet, encryptedMode: encryptedMode);
  }

  @override
  void processPacket(Packet packet) {
    super.processPacket(packet);
    if (packet.command == Command.PONG) {
      _ackFails = 0;  // positively confirmed: full budget back
    } else if (packet.command == Command.FAIL) {
      _handleFail(packet);
    }
  }

  void _handleFail(Magpie packet) {
    final info = decodePayload(packet.payload);
    if (info['src-command'] == null ||
        info['src-target'] != null || info['sources'] != null) {
      return;  // not a "connection unconfirmed" FAIL
    }
    _ackFails += 1;
    final now = DateTime.now();
    final last = _lastResend;
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      return;
    }
    _lastResend = now;
    final ack = _lastAck;
    if (_ackFails < 3 && ack != null) {
      print('<< connection unconfirmed - re-sending my "ACK!" (#$_ackFails)');
      sendPacket(ack, encryptedMode: false);
    } else {
      print('<< unconfirmed x$_ackFails - re-handshaking');
      reconnect(now);
      _ackFails = 0;
    }
  }
}

class DemoBridgeFactory extends BridgeFactory {
  DemoBridgeFactory(super.enigma, super.config);

  @override
  BridgeLink createLink(RawDatagramSocket socket, SocketAddress remote,{
    required MagpieDelegate delegate
  }) => DemoBridgeLink(this, socket, remote,
    enigma: enigma,
    config: config,
    delegate: delegate,
  );
}

Future<void> main() async {
  final server = (host: InternetAddress.loopbackIPv4, port: 9527);
  const peer = 42;  // the peer's bid, announced out-of-band

  // 1. the hub binds one shared UDP socket for every connection; the
  //    delegate observes every packet received through the links.
  //    The demo server (sdk-py) registers the same demo secret 'TW9reS'
  //    out of the box; for production, load your shared app secrets
  //    from a file instead. An empty Enigma = plain handshake mode,
  //    accepted only by a server with encrypted mode OFF.
  final enigma = Enigma();
  enigma.updateSecrets({
    'TW9reS': base64Decode('TW9reSBsb3ZlcyBNYXkgTGVlIGZvcmV2ZXIh'),
  });
  final config = Config();
  // custom factories inject the app's own link subclass (the FAIL policy)
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final hub = MagHub(socket,
    directFactory: DirectFactory(enigma, config),
    bridgeFactory: DemoBridgeFactory(enigma, config),
    delegate: PacketPrinter());

  // 2. connect to the relay server (B=1): the three-way handshake runs
  //    in the background until the link is [ready]
  final bridge = hub.connectBridge(server);
  var waited = 0;
  while (!bridge.ready && waited < 50) {  // 50 x 100ms = 5s deadline
    await Future.delayed(const Duration(milliseconds: 100));
    waited++;
  }
  if (!bridge.ready) {
    print('no relay server on ${server.host}:${server.port} - start one first');
    hub.close();
    return;
  }
  print('bridge ready, bid = ${bridge.bid}');

  // 3. accept the peer's bid: data from bid 42 will be forwarded to us
  bridge.accept([peer]);

  // 4. send a message to the peer (sn increments per message)
  var sn = 0;
  final payload = Uint8List.fromList(utf8.encode('hello magpie'));
  final ok = hub.getBridgePipe(server, peer)?.sendData(payload, sn: ++sn) ?? false;
  print(ok ? '>> hello magpie' : '>> send failed');

  // 5. direct connection to a peer (B=0, stateless handshake): the
  //    peer's socket address comes from out-of-band too (e.g. the
  //    'observedAddress' carried by the bridge handshake)
  final peerAddr = (host: InternetAddress.loopbackIPv4, port: 9528);
  final directPipe = hub.getDirectPipe(peerAddr);
  final directOk = directPipe?.sendData(payload, sn: ++sn) ?? false;
  print(directOk ? '>> direct hello' : '>> direct send failed');

  // ... keep the process alive to receive the peer's replies
  for (var i = 0; i < 5; i++) {
    hub.keepAlive(DateTime.now());  // drive heartbeats / re-connects
    await Future.delayed(const Duration(seconds: 1));
  }
  hub.disconnect(server);
  hub.disconnect(peerAddr);

  // done: disconnects every link and closes the shared socket
  hub.close();
}
