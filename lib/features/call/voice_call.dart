import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

class VoiceCall extends StatefulWidget {
  final String callerID;
  final String receiverID;
  final bool isCaller;

  const VoiceCall({
    super.key,
    required this.callerID,
    required this.receiverID,
    this.isCaller = true,
  });

  @override
  State<VoiceCall> createState() => _VoiceCallState();
}

class _VoiceCallState extends State<VoiceCall> {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  late final DocumentReference<Map<String, dynamic>> _callDoc;
  late bool _isCaller;
  String _statusText = "Connecting...";
  final List<StreamSubscription> _subscriptions = [];
  bool _ended = false;
  bool _remoteSet = false;

  @override
  void initState() {
    super.initState();
    _isCaller = widget.isCaller;
    final ids = [widget.callerID, widget.receiverID]..sort();
    _callDoc = _db.collection("calls").doc(ids.join('_'));
    startCall();
  }

  Future<void> _ensurePermissions() async {
    if (kIsWeb) return;
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) {
      throw Exception("Microphone permission is required");
    }
  }

  Future<void> startCall() async {
    try {
      await _ensurePermissions();
      final config = {
        "iceServers": [
          {"urls": "stun:stun.l.google.com:19302"},
        ]
      };

      _pc = await createPeerConnection(config);
      _localStream = await navigator.mediaDevices.getUserMedia({"audio": true});
      _pc!.addStream(_localStream!);

      _pc!.onTrack = (_) {
        // audio track plays automatically once attached to peer connection
      };

      _pc!.onIceCandidate = (c) {
        if (c.candidate == null) return;
        _callDoc
            .collection(_isCaller ? "callerCandidates" : "calleeCandidates")
            .add({
          'candidate': c.candidate,
          'sdpMid': c.sdpMid,
          'sdpMLineIndex': c.sdpMLineIndex,
        });
      };

      final existing = await _callDoc.get();
      final data = existing.data();
      final hasOffer = data != null && data["offer"] != null;

      if (_isCaller) {
        await _createOffer();
      } else if (hasOffer) {
        await _answerOffer(data!["offer"] as Map<String, dynamic>);
      } else {
        if (mounted) {
          setState(() {
            _statusText = "Waiting for caller...";
          });
        }
      }

      _listenForRemoteSdp();
      _listenForRemoteIce();
      _listenForHangup();

      if (mounted) {
        setState(() {
          _statusText = "Call in progress";
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusText = "Call failed: $e";
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Appel vocal indisponible: $e")),
        );
        Navigator.pop(context);
      }
    }
  }

  Future<void> _createOffer() async {
    if (_pc == null) return;
    final offer = await _pc!.createOffer();
    await _pc!.setLocalDescription(offer);
    await _callDoc.set({
      "offer": {"sdp": offer.sdp, "type": offer.type},
      "caller": widget.callerID,
      "receiver": widget.receiverID,
      "callType": "voice"
    }, SetOptions(merge: true));
    _isCaller = true;
  }

  Future<void> _answerOffer(Map<String, dynamic> offer) async {
    if (_pc == null) return;
    final remote = RTCSessionDescription(
      offer["sdp"],
      offer["type"] ?? "offer",
    );
    await _pc!.setRemoteDescription(remote);
    _remoteSet = true;
    final answer = await _pc!.createAnswer();
    await _pc!.setLocalDescription(answer);
    await _callDoc.set({
      "answer": {"sdp": answer.sdp, "type": answer.type},
      "caller": offer["caller"] ?? widget.callerID,
      "receiver": offer["receiver"] ?? widget.receiverID,
      "callType": "voice"
    }, SetOptions(merge: true));
    _isCaller = false;
  }

  void _listenForRemoteSdp() {
    final sub = _callDoc.snapshots().listen((snap) async {
      if (!snap.exists || _pc == null) return;
      final data = snap.data();
      if (data == null) return;

      if (_isCaller && data["answer"] != null && !_remoteSet) {
        final answer = data["answer"] as Map<String, dynamic>;
        await _pc!.setRemoteDescription(
          RTCSessionDescription(answer["sdp"], answer["type"] ?? "answer"),
        );
        _remoteSet = true;
      } else if (!_isCaller && data["offer"] != null && !_remoteSet) {
        await _answerOffer(data["offer"] as Map<String, dynamic>);
      }
    });
    _subscriptions.add(sub);
  }

  void _listenForRemoteIce() {
    final sub = _callDoc
        .collection(_isCaller ? "calleeCandidates" : "callerCandidates")
        .snapshots()
        .listen((snapshot) {
      for (var change in snapshot.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final data = change.doc.data();
        if (data == null) continue;
        _pc?.addCandidate(
          RTCIceCandidate(
            data['candidate'],
            data['sdpMid'],
            data['sdpMLineIndex'],
          ),
        );
      }
    });
    _subscriptions.add(sub);
  }

  void _listenForHangup() {
    final sub = _callDoc.snapshots().listen((snap) {
      if (!snap.exists && !_ended && mounted) {
        _statusText = "Call ended";
        hangUp();
      }
    });
    _subscriptions.add(sub);
  }

  Future<void> _cleanupCallDocument() async {
    try {
      final callerCandidates = await _callDoc.collection("callerCandidates").get();
      for (var doc in callerCandidates.docs) {
        await doc.reference.delete();
      }
      final calleeCandidates = await _callDoc.collection("calleeCandidates").get();
      for (var doc in calleeCandidates.docs) {
        await doc.reference.delete();
      }
      await _callDoc.delete();
    } catch (_) {
      // Ignore cleanup errors
    }
  }

  Future<void> hangUp() async {
    _ended = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    await _localStream?.dispose();
    await _pc?.close();
    await _cleanupCallDocument();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _localStream?.dispose();
    _pc?.close();
    _cleanupCallDocument();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black87,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.call, color: Colors.green, size: 120),
            const SizedBox(height: 20),
            Text(_statusText, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 40),
            ElevatedButton(
              onPressed: hangUp,
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child: const Icon(Icons.call_end),
            ),
          ],
        ),
      ),
    );
  }
}
