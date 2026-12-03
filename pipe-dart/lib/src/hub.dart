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

import 'utils/config.dart';
import 'utils/enigma.dart';

import 'base.dart';
import 'bridge.dart';
import 'direct.dart';

/// UDP hub: wraps one shared socket and multiplexes every [MagLink]
/// registered on it.
///
/// The hub runs no timers: call [MagHub.keepAlive] periodically from
/// your own timer/scheduler (e.g. once a second) - it heartbeats idle
/// links and re-connects the dead ones.
///
/// Usage:
/// ```
/// var enigma = Enigma();
/// enigma.updateSecrets(secrets);
/// var config = Config();
/// var directFactory = DirectFactory(enigma, config);
/// var bridgeFactory = BridgeFactory(enigma, config);
/// var hub = MagHub(socket,
///   directFactory: directFactory,
///   bridgeFactory: bridgeFactory,
///   delegate: delegate);  // or MagHub.create(...)
/// var bridge = hub.connectBridge(server);  // bridge connection (B=1)
/// var direct = hub.connect(peer);          // direct connection (B=0)
/// ...
/// hub.disconnect(remote);
/// hub.close();
/// ```
///
/// Incoming datagrams are dispatched to the connection matching the
/// sender's endpoint; datagrams from unregistered endpoints are
/// reported to the app delegate ([MagpieDelegate.onUnknownPeer]).
class MagHub {
  /// Create the hub on a pre-bound `socket`: the app controls the
  /// binding (e.g. a fixed port).
  ///
  /// The factories carry the [Enigma] (feeding the encrypted handshake,
  /// docs/client.md section 5.2) and the [Config] timing knobs - build
  /// and load the enigma before creating the hub.
  MagHub(this._socket, {
    required DirectFactory directFactory,
    required BridgeFactory bridgeFactory,
    required MagpieDelegate delegate
  }) : _delegate = delegate {
    // factories
    _directFactory = directFactory;
    _bridgeFactory = bridgeFactory;
    // pump the shared socket: route each datagram to its connection;
    // socket-level errors are swallowed (see [_onSocketError])
    _socket.listen(_onEvent, onError: _onSocketError);
  }

  final MagpieDelegate _delegate;

  late final DirectFactory _directFactory;
  late final BridgeFactory _bridgeFactory;

  /// The shared local UDP socket (bound once, used by all links).
  final RawDatagramSocket _socket;

  /// All live bridge links (B=1), keyed by the relay server's endpoint.
  final Map<SocketAddress, BridgeLink> _bridgeLinks = {};

  /// All live direct links (B=0), keyed by the peer's endpoint.
  final Map<SocketAddress, DirectLink> _directLinks = {};

  /// Create the hub: bind the shared UDP socket on [host]:[port]
  /// (defaults: all IPv4 interfaces, ephemeral port); the [enigma]
  /// feeds the encrypted handshake (docs/client.md section 5.2).
  static Future<MagHub> create({
    InternetAddress? host, int port = 0,
    required Enigma enigma, Config? config,
    required MagpieDelegate delegate
  }) async {
    config ??= Config();
    host ??= InternetAddress.anyIPv4;
    final socket = await RawDatagramSocket.bind(host, port);
    return MagHub(socket,
      directFactory: DirectFactory(enigma, config),
      bridgeFactory: BridgeFactory(enigma, config),
      delegate: delegate,
    );
  }

  /// Register a direct link to the peer endpoint [remote] (B=0).
  /// Returns the existing link when that endpoint is already
  /// registered (idempotent).
  DirectLink connect(SocketAddress remote) {
    var link = _directLinks[remote];
    if (link == null) {
      link = _directFactory.createLink(_socket, remote, delegate: _delegate);
      _directLinks[remote] = link;
      link.connect();  // send "SYN?" (stateless handshake)
    }
    return link;
  }

  /// Register a bridge link to the relay server [remote] (B=1); starts
  /// the handshake. Returns the existing link when that endpoint is
  /// already registered (idempotent).
  BridgeLink connectBridge(SocketAddress remote) {
    var link = _bridgeLinks[remote];
    if (link == null) {
      link = _bridgeFactory.createLink(_socket, remote, delegate: _delegate);
      _bridgeLinks[remote] = link;
      link.connect();  // send "SYN?"
    }
    return link;
  }

  /// Remove the connection to the remote endpoint [remote] (sends
  /// "FIN?" for a bridge connection). Returns the removed connection,
  /// or null when that endpoint is not registered.
  MagLink? disconnect(SocketAddress remote) {
    MagLink? link = _directLinks.remove(remote);
    if (link == null) {
      link = _bridgeLinks.remove(remote);
      if (link == null) {
        return null;
      }
    }
    link.disconnect();  // bridge/direct: send "FIN?"
    return link;
  }

  /// Close the hub: disconnect every registered link (bridge links send
  /// their "FIN?" waves) and then close the shared socket. The hub is
  /// empty afterwards; create a new one to continue.
  void close() {
    for (var link in _bridgeLinks.values) {
      link.disconnect();
    }
    for (var link in _directLinks.values) {
      link.disconnect();
    }
    _bridgeLinks.clear();
    _directLinks.clear();
    _socket.close();
  }

  /// The registered direct link for the endpoint [remote], or null when
  /// not connected (no auto-dial - use [connect] for that).
  DirectLink? getDirectLink(SocketAddress remote) => _directLinks[remote];

  /// The registered bridge link for the relay server [remote], or null
  /// when not connected (no auto-dial - use [connectBridge] for that).
  BridgeLink? getBridgeLink(SocketAddress remote) => _bridgeLinks[remote];

  /// Get the direct pipe to the peer [remote] (B=0): connect first,
  /// then return the pipe of the direct link.
  ///
  /// Returns null when no pipe factory can build it.
  MagPipe? getDirectPipe(SocketAddress remote) {
    final link = connect(remote);
    return link.getPipe(0);
  }

  /// Get the bridge pipe to the peer [target] through the relay server
  /// at [remote] (B=1): connect first, then return the pipe bound to
  /// [target] on the bridge link.
  ///
  /// When the peer pipe doesn't exist yet and the link is ready, an
  /// `accept([target])` is sent automatically to permit the target,
  /// then the pipe is looked up again.
  ///
  /// Returns null when no pipe factory can build it,
  /// or the link is not ready yet (no "ACK!" received).
  MagPipe? getBridgePipe(SocketAddress remote, int target) {
    final link = connectBridge(remote);
    var pipe = link.getPipe(target);
    if (pipe == null && target != 0 && link.bid != 0) {
      // no pipe for this bid yet: permit it, then look up again
      link.accept([target]);
      pipe = link.getPipe(target);
    }
    return pipe;
  }

  /// The run loop: scan all links on schedule, calling what each link
  /// needs (docs/client.md section 6, section 8):
  ///   * bridge link - [BridgeLink.needsReconnect] when the server record
  ///     is likely gone or the handshake is stuck (re-handshake), else
  ///     [BridgeLink.heartbeat] when idle;
  ///   * direct link - [DirectLink.reconnect] while the handshake is
  ///     unfinished (rate-limited "SYN?" retries), else
  ///     [DirectLink.heartbeat] when idle.
  void keepAlive([DateTime? now]) {
    for (var link in _bridgeLinks.values) {
      if (link.needsReconnect(now)) {
        link.reconnect(now);
      } else if (link.needsHeartbeat(now)) {
        link.heartbeat(now);
      }
    }
    for (var link in _directLinks.values) {
      if (link.needsReconnect(now)) {
        link.reconnect(now);
      } else if (link.needsHeartbeat(now)) {
        link.heartbeat(now);
      }
    }
  }

  /// Socket-level error: the hub has no error channel to the app, so it
  /// is swallowed here - one bad datagram must not tear down the shared
  /// event loop. Link-level send failures are already reported through
  /// [MagpieDelegate.onPacketFailed].
  void _onSocketError(Object error, StackTrace stack) {
    // intentionally ignored
  }

  /// Route each incoming datagram to the connection matching the sender's
  /// endpoint; datagrams from unregistered endpoints are reported to the
  /// app delegate ([MagpieDelegate.onUnknownPeer]) - the app decides
  /// whether to dial them.
  void _onEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) {
      return;
    }
    Datagram? dg;
    while ((dg = _socket.receive()) != null) {
      final remote = (host: dg!.address, port: dg.port);
      final link = _bridgeLinks[remote] ?? _directLinks[remote];
      if (link == null) {
        // unknown endpoint: the app decides - dial or ignore
        _delegate.onUnknownPeer(dg.data, remote);
      } else {
        link.onReceived(dg.data);
      }
    }
  }
}
