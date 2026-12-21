import 'dart:async';

import 'package:flutter/services.dart';

/// Android needs a `WifiManager.MulticastLock` held while UDP broadcast
/// datagrams are received; iOS needs nothing extra. The lock lives only while
/// a Share picker or Receive session is open.
class NearbyPlatform {
  NearbyPlatform._();

  static const _channel = MethodChannel('monolith/nearby');
  static bool _held = false;

  static Future<void> acquireMulticastLock() async {
    if (_held) return;
    try {
      await _channel.invokeMethod<void>('acquireMulticastLock');
      _held = true;
    } on MissingPluginException {
      // Non-Android platforms have no multicast-lock requirement.
    } on PlatformException {
      // A denied lock degrades discovery to send-only; share still works.
    }
  }

  /// Android only: `ip/prefix` of each Wi-Fi/Ethernet network and whether a
  /// VPN is up. Returns null where the platform has no such call (iOS,
  /// tests); callers then fall back to `NetworkInterface.list`.
  static Future<({List<String> addresses, bool vpn})?> localNetworks() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'localNetworks',
      );
      if (raw == null) return null;
      final addresses = raw['addresses'];
      return (
        addresses: addresses is List
            ? addresses.whereType<String>().toList()
            : const <String>[],
        vpn: raw['vpn'] == true,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<void> releaseMulticastLock() async {
    if (!_held) return;
    _held = false;
    try {
      await _channel.invokeMethod<void>('releaseMulticastLock');
    } on MissingPluginException {
      // Non-Android platforms have no multicast-lock requirement.
    } on PlatformException {
      // Released or never held on the platform side — nothing more to do.
    }
  }
}
