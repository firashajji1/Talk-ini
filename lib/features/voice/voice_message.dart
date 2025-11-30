import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../services/auth/auth_service.dart';
import '../../services/chat/chat_service.dart';

class VoiceMessage {
  final AudioRecorder _recorder = AudioRecorder();
  final AuthService _auth = AuthService();
  final ChatService _chatService = ChatService();
  DateTime? _recordingStartTime;
  String? _lastError;

  void dispose() {
    _recorder.dispose();
  }

  Future<void> requestPermission() async {
    if (kIsWeb) return;
    final status = await Permission.microphone.request();
    if (status != PermissionStatus.granted) {
      throw Exception('Microphone permission not granted');
    }
  }

  Future<String?> startRecording() async {
    if (kIsWeb) {
      // On web, permission handled by browser; still pass a dummy path (required by API).
      _recordingStartTime = DateTime.now();
      final path = 'web_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      return path;
    }
    if (!await Permission.microphone.isGranted) {
      await requestPermission();
    }

    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/audio_${DateTime.now().millisecondsSinceEpoch}.m4a';

    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 44100,
        numChannels: 1,
      ),
      path: path,
    );
    _recordingStartTime = DateTime.now();
    return path;
  }

  /// Returns null on success; otherwise a user-friendly error message.
  Future<String?> stopAndSend(String receiverID) async {
    _lastError = null;
    final path = await _recorder.stop();
    if (kIsWeb || path == null) {
      // Web upload not supported yet; just stop recording gracefully.
      _recordingStartTime = null;
      _lastError = "Envoi vocal non supporté sur cette plateforme";
      return _lastError;
    }

    final file = File(path);
    try {
      if (!await file.exists()) {
        _lastError = "Fichier audio introuvable";
        return _lastError;
      }

      final duration = _recordingStartTime != null
          ? DateTime.now().difference(_recordingStartTime!)
          : Duration.zero;

      final currentUser = _auth.getCurrentUser();
      if (currentUser == null) {
        _lastError = "Utilisateur déconnecté";
        return _lastError;
      }

      final ref = FirebaseStorage.instance
          .ref("voice/${DateTime.now().millisecondsSinceEpoch}.m4a");
      await ref.putFile(file);
      final url = await ref.getDownloadURL();

      await _chatService.sendMessage(
        receiverID,
        "[Voice Message]",
        isVoice: true,
        voiceUrl: url,
        voiceDuration: duration.inMilliseconds,
      );
      return null;
    } catch (e) {
      debugPrint("Voice send failed: $e");
      _lastError = "Échec de l'envoi: $e";
      return _lastError;
    } finally {
      _recordingStartTime = null;
      if (await file.exists()) {
        await file.delete();
      }
    }
  }
}
