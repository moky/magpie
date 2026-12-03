/* license: https://mit-license.org
 *
 *  Magpie Bridge
 *
 *                               Written in 2026 by Moky <albert.moky@gmail.com>
 *
 * ==============================================================================
 * The MIT License (MIT)
 *
 * Copyright (c) 2026 Albert Moky
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 * ==============================================================================
 */
import 'dart:io';
import 'dart:typed_data';

import 'package:magpie_bridge/factory.dart';
import 'package:magpie_bridge/protocol.dart';

import 'utils/config.dart';
import 'utils/enigma.dart';
import 'utils/payload.dart';

import 'base.dart';
import 'link.dart';
import 'pipe.dart';

/// Factory: builds direct pipes and wires the app's delegate.
///
/// The default implementations build plain pipes; applications with
/// special needs extend this class and override `createXxx`.
class DirectFactory extends DirectPacketFactory {
  DirectFactory(this.enigma, this.config);

  // protected
  final Enigma enigma;
  final Config config;

  /// Build a pipe bound to the given connection.
  DirectPipe createPipe(MagLink conn) => DirectPipe(conn);

  /// Build a link to the peer endpoint: the link shares this factory
  /// (`directFactory: this`), so its pipes are built by it too.
  DirectLink createLink(RawDatagramSocket socket, SocketAddress remote,{
    required MagpieDelegate delegate
  }) => DirectLink(this, socket, remote,
    enigma: enigma,
    config: config,
    delegate: delegate,
  );

}

/// Link to a peer directly (B=0): the three-way handshake (SYN?/SYN!/
/// ACK!) establishes the connection without secret/token; data packets
/// are answered with "COPY" and handed to the pipe to process.
///
/// Direct links are unauthenticated by design: the app layer owns
/// payload security, the connection layer stays stateless and light
/// (unlike the bridge link - its server is a long-lived public target,
/// hence the encrypted handshake there).
class DirectLink extends BaseLink with PayloadMixIn {
  DirectLink(this._factory, super.socket, super.remoteAddress, {
    required super.enigma,
    required super.config,
    required super.delegate
  });

  /// Builds the packets and the pipes for this link: the same factory
  /// instance is shared by every link wired by it.
  final DirectFactory _factory;

  @override
  bool get ready => _ready;
  bool _ready = false;

  @override
  bool get closed => _closed;
  bool _closed = false;

  @override
  Uint8List? get secret => _secret;
  Uint8List? _secret;

  // protected
  String get className {
    String name = 'DirectLink';
    assert(() {
      name = runtimeType.toString();
      return true;
    }());
    return name;
  }

  @override
  String toString() => '$className{'
      'remote=$remoteAddress, observed=$observedAddress}';

  /// The pipe to the peer: created at dial time (initiator role), or
  /// on the peer's "ACK!" (responder role) - see [connect]/[_handleAck].
  DirectPipe? _directPipe;

  /// "SYN?" retries sent since the dial began (reset when the handshake
  /// completes).
  int _connectAttempts = 0;

  /// Initiator side: send a "SYN?" to start the three-way handshake
  /// (docs/workflow.md section 2.3). Both sides may call [connect] - the
  /// simultaneous open converges.
  @override
  void connect([DateTime? now]) {
    _closed = false;  // (re-)open: re-grant the retry budget
    now ??= DateTime.now();
    final request = {
      'time': now.millisecondsSinceEpoch / 1000.0,
    };
    // the pipe to the peer: created at dial time (initiator role), so
    // the app can fire early - packets are queued until ready
    _directPipe ??= _newPipe();
    sendPacket(_factory.syn(
      encodePayload(request),
    ));
  }

  /// Send a "FIN?" wave to the peer: close the direct connection
  /// (docs/workflow.md section 3).
  @override
  void disconnect([DateTime? now]) {
    _ready = false;
    _closed = true;  // intentional close: the run loop stops re-dialing
    now ??= DateTime.now();
    final request = {
      'time': now.millisecondsSinceEpoch / 1000.0,
    };
    sendPacket(_factory.fin(
      encodePayload(request),
    ));
  }

  /// Re-send the "SYN?" while the handshake is unfinished (docs/workflow.md
  /// section 2.3): the run loop calls this instead of [heartbeat] while
  /// [needsReconnect] is true (UDP may lose the first datagram).
  ///
  /// The rate limit itself lives in [needsReconnect]; this only caps the
  /// attempt count at [Config.handshakeRetryLimit] - past it the link
  /// goes quiet and the app decides whether to drop it.
  ///
  /// Returns true when the handshake retry goes out; false when the
  /// retry budget is exhausted - nothing is sent, the link keeps its
  /// previous state (still "ready" if it was) and the caller should
  /// drop and re-dial the link instead.
  bool reconnect([DateTime? now]) {
    if (_connectAttempts >= config.handshakeRetryLimit) {
      // give up: keep quiet, the upper layer decides
      return false;
    }
    // count this dial before sending
    _connectAttempts += 1;
    connect(now);
    return true;
  }

  /// A direct link holds no server record that could go stale: once
  /// handshook, the run loop heartbeats and a dead peer is the app
  /// layer's call.
  @override
  bool isSessionStale([DateTime? now]) => false;

  /// Idle-triggered heartbeat (docs/client.md section 6): send a "PING" with
  /// the payload `{"time": ...}`. Always sends - gate the call with
  /// [needsHeartbeat] the way [MagHub.keepAlive] does.
  ///
  /// Direct packets carry no attachment (no shared secret); PONGs are
  /// neither awaited nor retransmitted.
  @override
  void heartbeat([DateTime? now]) {
    now ??= DateTime.now();
    final request = {
      'time': now.millisecondsSinceEpoch / 1000.0,
    };
    sendPacket(_factory.ping(
      encodePayload(request),
    ));
  }

  /// Respond to the peer's "SYN?": reply "SYN!" (responder side of the
  /// three-way handshake, docs/workflow.md section 2.3) with the peer's
  /// observed address in the "UDP" field (`ip:port` for IPv4,
  /// `[ip]:port` for IPv6, same format as the bridge server).
  void _handleSyn(Magpie packet) {
    final host = remoteAddress.host.address;
    final port = remoteAddress.port;
    final observed = host.contains(':')
        ? '[$host]:$port'   // IPv6 literal
        : '$host:$port';
    final now = DateTime.now();
    final response = {
      'time': now.millisecondsSinceEpoch / 1000.0,
      'UDP': observed,
    };
    sendPacket(_factory.synAck(
      encodePayload(response),
    ));
  }

  /// The peer's "SYN!" received (initiator side): confirm with "ACK!".
  void _handleSynAck(Magpie packet) {
    final info = decodePayload(packet.payload);
    // the peer-observed address of this socket
    final udp = info['UDP'];
    if (udp is String) {
      observedAddress = udp;
    }
    final now = DateTime.now();
    final response = {
      'time': now.millisecondsSinceEpoch / 1000.0,
    };
    sendPacket(_factory.ack(
      encodePayload(response),
    ));
    _ready = true;
    _connectAttempts = 0;  // handshake complete: retry counter resets

    // flush the packets the app fired before the handshake completed
    drain();
  }

  /// The peer's "ACK!" received (responder side): handshake complete.
  void _handleAck(Magpie packet) {
    _ready = true;
    _connectAttempts = 0;  // handshake complete: retry counter resets
    // the pipe to the peer: created when the handshake completes
    // (responder role) - the initiator dials first, the responder's
    // pipe is born on the peer's "ACK!"
    _directPipe ??= _newPipe();

    // flush the packets the app fired before the handshake completed
    drain();
  }

  /// Reply "FIN!" to the peer's "FIN?" (minimal wave - the reverse
  /// close is up to the upper layer).
  void _handleFin(Magpie packet) {
    final now = DateTime.now();
    final request = {
      'time': now.millisecondsSinceEpoch / 1000.0,
    };
    sendPacket(_factory.finAck(
      encodePayload(request),
      packet,
    ));
  }

  /// Build a pipe bound to this connection: the factory is
  /// ctor-injected, so the link always builds its own pipe kind.
  DirectPipe? _newPipe() => _factory.createPipe(this);

  @override
  Packet? parsePacket(Uint8List data) {
    final packet = _factory.parse(data);
    if (packet == null) {
      return null;  // silently drop malformed datagrams
    } else if (packet.bid != 0) {
      return null;  // forged source: not for this connection
    }
    // direct packets carry no attachment (docs/protocol.md section 4)
    return packet;
  }

  @override
  void processPacket(Packet packet) {
    super.processPacket(packet);
    switch (packet.command) {
      case Command.SYN:
        _handleSyn(packet);
        break;
      case Command.SYN_ACK:
        _handleSynAck(packet);
        break;
      case Command.ACK:
        _handleAck(packet);
        break;
      case Command.FIN:
        // the peer is closing: reply "FIN!" (minimal wave - the reverse
        // close is up to the upper layer)
        _handleFin(packet);
        break;
    }
  }

  @override
  MagPipe? getPipe(int remote) {
    assert(remote == 0, 'direct connection has no bid: $remote');
    return _directPipe;
  }

}
