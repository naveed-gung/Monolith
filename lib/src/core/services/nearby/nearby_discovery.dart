import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'nearby_channel.dart';
import 'nearby_platform.dart';
import 'nearby_wire.dart';

/// Opt-in UDP discovery on port 45881, matching `lan.rs` exactly. The query is
/// `{"app":"monolith-music","version":1,"type":"discover","nonce":"<32 hex>"}`;
/// a receiving session answers its source with `available` carrying its TCP
/// port, generated session alias and SHA-256 DER certificate fingerprint.
/// Discovery is unauthenticated — the fingerprint pins the TLS endpoint and
/// explicit recipient consent protects each song.
class NearbyPeer {
  const NearbyPeer({
    required this.name,
    required this.address,
    required this.port,
    required this.fingerprint,
  });

  /// `alias · ipv4` picker label.
  final String name;
  final InternetAddress address;
  final int port;
  final String fingerprint;

  /// Stable device ID across automatic list refreshes: a peer that disappears
  /// cannot reroute Send because the selected peer's address+fingerprint is
  /// fixed at tap time.
  String get id => '${address.address}:$port:$fingerprint';
}

/// Parses an `available` reply, port of `parse_peer` in lan.rs: local source
/// IP, exact app/version/type, echoed nonce, port 1–65535, a 64-hex
/// fingerprint and a bounded control-free alias.
NearbyPeer? nearbyParsePeer(
  Object? value,
  InternetAddress source,
  String nonce,
) {
  if (value is! Map ||
      !nearbyLocalAddress(source) ||
      value['app'] != 'monolith-music' ||
      value['version'] != 1 ||
      value['type'] != 'available' ||
      value['nonce'] != nonce) {
    return null;
  }
  final rawPort = value['port'];
  final port = rawPort is int ? rawPort : 0;
  if (port <= 0 || port > 65535) return null;
  final fingerprint = value['fingerprint'] as String?;
  if (fingerprint == null || !nearbyValidFingerprint(fingerprint)) return null;
  final alias = value['alias'] as String?;
  if (alias == null ||
      alias.trim().isEmpty ||
      utf8.encode(alias).length > 64 ||
      alias.codeUnits.any((c) => c < 0x20 || (c >= 0x7f && c <= 0x9f))) {
    return null;
  }
  return NearbyPeer(
    name: '${alias.trim()} · ${source.address}',
    address: source,
    port: port,
    fingerprint: fingerprint.toLowerCase(),
  );
}

/// One private IPv4 network this device sits on.
class NearbyLocalNetwork {
  const NearbyLocalNetwork(this.address, this.prefixLength);

  final InternetAddress address;
  final int prefixLength;

  /// Directed broadcast of this subnet; a /24 is assumed when the prefix is
  /// unusable (unknown, host route, or wider than /8).
  InternetAddress get broadcast {
    final prefix = prefixLength >= 8 && prefixLength <= 30 ? prefixLength : 24;
    final ip = _ipv4ToInt(address);
    final mask = (0xffffffff << (32 - prefix)) & 0xffffffff;
    return _intToIpv4((ip & mask) | (~mask & 0xffffffff));
  }

  /// Unicast sweep targets: every other host of this subnet when it is a /24
  /// or smaller, otherwise only this device's own /24 (a /16 is 65k hosts).
  List<InternetAddress> get sweep {
    final prefix = prefixLength >= 24 && prefixLength <= 30 ? prefixLength : 24;
    final ip = _ipv4ToInt(address);
    final mask = (0xffffffff << (32 - prefix)) & 0xffffffff;
    final network = ip & mask;
    final last = network | (~mask & 0xffffffff);
    return [
      for (var host = network + 1; host < last; host++)
        if (host != ip) _intToIpv4(host),
    ];
  }

  @override
  String toString() => '${address.address}/$prefixLength';
}

int _ipv4ToInt(InternetAddress address) {
  final b = address.rawAddress;
  return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
}

InternetAddress _intToIpv4(int value) => InternetAddress(
  '${(value >> 24) & 255}.${(value >> 16) & 255}.${(value >> 8) & 255}.${value & 255}',
);

/// This device's private, non-loopback IPv4 networks and whether a VPN is up.
/// Android asks `ConnectivityManager` (real prefix, works where
/// `NetworkInterface.list` comes back empty); everything found by
/// `NetworkInterface.list` is merged in too so a phone hotspot still counts.
Future<({List<NearbyLocalNetwork> networks, bool vpn})>
nearbyLocalNetworks() async {
  final networks = <NearbyLocalNetwork>[];
  final seen = <String>{};
  void add(InternetAddress address, int prefix) {
    final b = address.rawAddress;
    if (address.type != InternetAddressType.IPv4 ||
        b[0] == 127 ||
        !nearbyLocalAddress(address) ||
        !seen.add(address.address)) {
      return;
    }
    networks.add(NearbyLocalNetwork(address, prefix));
  }

  final platform = await NearbyPlatform.localNetworks();
  for (final entry in platform?.addresses ?? const <String>[]) {
    final slash = entry.indexOf('/');
    final ip = InternetAddress.tryParse(
      slash == -1 ? entry : entry.substring(0, slash),
    );
    final prefix = slash == -1
        ? 24
        : int.tryParse(entry.substring(slash + 1)) ?? 24;
    if (ip != null) add(ip, prefix);
  }
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        add(address, 24);
      }
    }
  } on SocketException {
    // Interface enumeration unavailable: keep what the platform reported.
  }
  return (networks: networks, vpn: platform?.vpn ?? false);
}

/// Parses a hand-typed host for "Connect by IP": a private IPv4 address
/// only, never loopback, never a hostname (no DNS lookups from this screen).
InternetAddress? nearbyParseManualHost(String text) {
  final address = InternetAddress.tryParse(text.trim());
  if (address == null ||
      address.type != InternetAddressType.IPv4 ||
      address.rawAddress[0] == 127 ||
      !nearbyLocalAddress(address)) {
    return null;
  }
  return address;
}

/// Where a scan sends its query. [broadcast] is repeated on every burst; the
/// unicast [sweep] goes out once per scan, paced, because hundreds of
/// datagrams to absent hosts sit in the kernel waiting for ARP and fill the
/// socket send buffer, after which every later send (including the
/// broadcasts) silently fails.
class NearbyTargets {
  const NearbyTargets({required this.broadcast, this.sweep = const []});

  final List<InternetAddress> broadcast;
  final List<InternetAddress> sweep;
}

/// Limited broadcast, each network's directed broadcast, any [extra]
/// (manually added) hosts, and a unicast sweep. Directed broadcast survives
/// Windows/VPN adapters that swallow 255.255.255.255; the sweep reaches iOS
/// devices (no multicast entitlement) and routers that filter broadcast.
NearbyTargets nearbyDiscoveryTargets(
  List<NearbyLocalNetwork> networks, {
  List<InternetAddress> extra = const [],
}) {
  final broadcast = <InternetAddress>[
    InternetAddress('255.255.255.255'),
    ...extra,
  ];
  final sweep = <InternetAddress>[];
  // Bound the sweep: a device rarely has more than a couple of real LAN
  // interfaces, and every /24 costs 253 datagrams.
  for (final network in networks.take(3)) {
    broadcast.add(network.broadcast);
    sweep.addAll(network.sweep);
  }
  return NearbyTargets(broadcast: broadcast, sweep: sweep);
}

/// One 2-second scan (lan.rs `discover`). Broadcast targets are repeated
/// three times inside the window because UDP is lossy on Wi-Fi; the sweep is
/// sent once, in small paced chunks. Cancellation is polled on every datagram
/// and timer tick. [ignoreFingerprint] drops this device's own responder.
/// Throws a [SocketException] when not a single query could be sent, so the
/// UI can say "no network" instead of an endless "searching".
Future<List<NearbyPeer>> nearbyDiscover({
  required NearbyCancel cancel,
  InternetAddress? broadcastAddress,
  NearbyTargets? targets,
  Duration window = const Duration(seconds: 2),
  int maxPeers = nearbyMaxPeers,
  String? ignoreFingerprint,
}) async {
  final plan = broadcastAddress != null
      ? NearbyTargets(broadcast: [broadcastAddress])
      : targets ??
            nearbyDiscoveryTargets((await nearbyLocalNetworks()).networks);
  final socket = await RawDatagramSocket.bind(
    InternetAddress.anyIPv4,
    0,
    reuseAddress: true,
  );
  try {
    socket.broadcastEnabled = true;
    final nonceBytes = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    );
    final nonce = nearbyHex(nonceBytes);
    final query = utf8.encode(
      jsonEncode({
        'app': 'monolith-music',
        'version': 1,
        'type': 'discover',
        'nonce': nonce,
      }),
    );
    var delivered = 0;
    bool sendTo(InternetAddress target) {
      try {
        // 0 means the send buffer is full (EAGAIN): Dart does not throw.
        if (socket.send(query, target, nearbyDiscoveryPort) > 0) {
          delivered++;
          return true;
        }
      } on SocketException {
        // Unreachable subnet/adapter: keep trying the remaining targets.
      }
      return false;
    }

    void burst() {
      for (final target in plan.broadcast) {
        sendTo(target);
      }
    }

    Future<void> sweep() async {
      const chunk = 24;
      for (var i = 0; i < plan.sweep.length; i += chunk) {
        if (cancel.cancelled) return;
        for (final target in plan.sweep.skip(i).take(chunk)) {
          if (!sendTo(target)) {
            // Let queued datagrams drain once, then retry this host.
            await Future<void>.delayed(const Duration(milliseconds: 15));
            sendTo(target);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 4));
      }
    }

    final ignored = ignoreFingerprint?.toLowerCase();
    final peers = <NearbyPeer>[];
    final seen = <String>{};
    final done = Completer<void>();
    // Datagrams only queue while the socket is listened to; the read event is
    // drained with receive() like the desktop's non-blocking poll.
    final subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? datagram;
      while ((datagram = socket.receive()) != null) {
        final source = datagram!.address;
        if (!nearbyLocalAddress(source) || datagram.data.length > 2048) {
          continue;
        }
        Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(datagram.data));
        } catch (_) {
          continue;
        }
        final peer = nearbyParsePeer(decoded, source, nonce);
        if (peer != null && peer.fingerprint != ignored && seen.add(peer.id)) {
          peers.add(peer);
          if (peers.length >= maxPeers && !done.isCompleted) {
            done.complete();
            return;
          }
        }
      }
    });
    burst();
    final repeats = [Timer(window * 0.3, burst), Timer(window * 0.6, burst)];
    try {
      await sweep();
      if (delivered == 0) {
        throw const SocketException(
          'This device cannot send on the local network',
        );
      }
      await Future.any([done.future, Future.delayed(window), cancel.onCancel]);
    } finally {
      for (final timer in repeats) {
        timer.cancel();
      }
      await subscription.cancel();
    }
    return peers;
  } finally {
    socket.close();
  }
}

/// Answers `discover` datagrams with the listening session's `available`
/// reply. Lives only while the Share screen is open (lan.rs `Listener`).
class NearbyDiscoveryResponder {
  NearbyDiscoveryResponder._(this._socket, this._subscription);

  final RawDatagramSocket _socket;
  final StreamSubscription<RawSocketEvent> _subscription;

  static Future<NearbyDiscoveryResponder> start({
    required int port,
    required String alias,
    required String fingerprint,
  }) async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      nearbyDiscoveryPort,
      reuseAddress: true,
    );
    final subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? datagram;
      // Bound work per event even if a peer floods discovery packets.
      var processed = 0;
      while ((datagram = socket.receive()) != null && processed++ < 8) {
        final source = datagram!.address;
        if (!nearbyLocalAddress(source) || datagram.data.length > 2048) {
          continue;
        }
        Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(datagram.data));
        } catch (_) {
          continue;
        }
        if (decoded is! Map) continue;
        final nonce = decoded['nonce'];
        if (decoded['app'] == 'monolith-music' &&
            decoded['version'] == 1 &&
            decoded['type'] == 'discover' &&
            nonce is String &&
            nonce.length == 32 &&
            nonce.codeUnits.every(
              (c) =>
                  (c >= 0x30 && c <= 0x39) ||
                  (c >= 0x61 && c <= 0x66) ||
                  (c >= 0x41 && c <= 0x46),
            )) {
          final reply = utf8.encode(
            jsonEncode({
              'app': 'monolith-music',
              'version': 1,
              'type': 'available',
              'nonce': nonce,
              'port': port,
              'alias': alias,
              'fingerprint': fingerprint,
            }),
          );
          socket.send(reply, source, datagram.port);
        }
      }
    });
    return NearbyDiscoveryResponder._(socket, subscription);
  }

  Future<void> close() async {
    await _subscription.cancel();
    _socket.close();
  }
}
