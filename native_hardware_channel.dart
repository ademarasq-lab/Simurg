import 'dart:async';
import 'package:flutter/services.dart';

class IncomingMeshEvent {
  final String type;
  final String peerId;
  final Uint8List? frame;

  const IncomingMeshEvent({required this.type, required this.peerId, this.frame});
}

class NativeHardwareChannel {
  static const MethodChannel _method = MethodChannel('simurg.native/hardware');
  static const EventChannel _events = EventChannel('simurg.native/mesh_frames');

  Stream<IncomingMeshEvent>? _meshStream;

  Future<Uint8List> wrapKey(Uint8List plaintext32) async {
    final res = await _method.invokeMethod<Uint8List>('wrapKey', plaintext32);
    if (res == null) throw StateError('Hardware wrapKey returned null');
    return res;
  }

  Future<Uint8List> unwrapKey(Uint8List wrappedBlob) async {
    final res = await _method.invokeMethod<Uint8List>('unwrapKey', wrappedBlob);
    if (res == null) throw StateError('Hardware unwrapKey returned null');
    return res;
  }

  Future<void> destroyHardwareKey() => _method.invokeMethod<void>('destroyHardwareKey');
  Future<void> startMesh(String ephemeralTokenHex) => _method.invokeMethod<void>('startMesh', ephemeralTokenHex);
  Future<void> sendMeshFrame(String peerId, Uint8List frame) =>
      _method.invokeMethod<void>('sendMeshFrame', {'peerId': peerId, 'frame': frame});
  Future<void> stopMesh() => _method.invokeMethod<void>('stopMesh');

  Stream<IncomingMeshEvent> watchMeshEvents() {
    _meshStream ??= _events.receiveBroadcastStream().map((raw) {
      final map = Map<String, dynamic>.from(raw as Map);
      return IncomingMeshEvent(
        type: map['type'] as String,
        peerId: map['peerId'] as String,
        frame: map['frame'] as Uint8List?,
      );
    }).asBroadcastStream();
    return _meshStream!;
  }
}
