// lib/models/message.dart
import 'package:cloud_firestore/cloud_firestore.dart';

class Message {
  final String senderID;
  final String senderEmail;
  final String recieverID;
  final String message;
  final Timestamp timestamp;
  final bool isImage;
  final bool isFile;
  final String? fileName;
  final bool isVoice;
  final String? voiceUrl;
  final int? voiceDuration;
  final int heartCount; 
  final List<String> likedBy;
  final bool seen;
  final List<String> deletedFor;
  

  Message({
    required this.senderID,
    required this.senderEmail,
    required this.recieverID,
    required this.message,
    required this.timestamp,
    this.isImage = false,
    this.isFile = false,
    this.fileName,
    this.isVoice = false,
    this.voiceUrl,
    this.voiceDuration,
    this.heartCount = 0,
    this.likedBy = const [],
    this.seen= false,
    this.deletedFor = const [],
  });

  Map<String, dynamic> toMap() {
    return {
      'senderID': senderID,
      'senderEmail': senderEmail,
      'recieverID': recieverID,
      'message': message,
      'timestamp': timestamp,
      'isImage': isImage,
      'isFile': isFile,
      'fileName': fileName,
      'isVoice': isVoice,
      'voiceUrl': voiceUrl,
      'voiceDuration': voiceDuration,
      'heartCount': heartCount,
      'likedBy': likedBy,
      'seen': seen,
      'deletedFor': deletedFor,
      
    };
  }

  factory Message.fromMap(Map<String, dynamic> map) {
    return Message(
      senderID: map['senderID'] ?? '',
      senderEmail: map['senderEmail'] ?? '',
      recieverID: map['recieverID'] ?? '',
      message: map['message'] ?? '',
      timestamp: map['timestamp'],
      isImage: map['isImage'] ?? false,
      isFile: map['isFile'] ?? false,
      fileName: map['fileName'],
      isVoice: map['isVoice'] ?? false,
      voiceUrl: map['voiceUrl'],
      voiceDuration: map['voiceDuration'],
      heartCount: map['heartCount'] ?? 0,
      seen : map['seen'] ?? false,
      likedBy: List<String>.from(map['likedBy'] ?? []),
      deletedFor: List<String>.from(map['deletedFor'] ?? []),
    );
  }
}
