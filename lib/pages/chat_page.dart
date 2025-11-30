// lib/pages/chat_page.dart
import 'package:audioplayers/audioplayers.dart';
import '../components/my_textfield.dart';
import '../features/call/video_call.dart';
import '../features/call/voice_call.dart';
import '../features/voice/voice_message.dart';
import '../models/message.dart';
import '../models/user_model.dart';
import '../services/auth/auth_service.dart';
import '../services/chat/chat_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_chat_bubble/chat_bubble.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_file/open_file.dart'; 
import 'package:intl/intl.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import '../themes/chat_background_theme.dart';

class ChatPage extends StatefulWidget {
  final String recieverEmail;
  final String recieverID;
  final String recieverUsername;

  const ChatPage({
    super.key,
    required this.recieverEmail,
    required this.recieverID,
    required this.recieverUsername,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final TextEditingController _messageController = TextEditingController();
  final ChatService _chatService = ChatService();
  final AuthService _authService = AuthService();
  final ImagePicker _picker = ImagePicker();
  final VoiceMessage _voiceMessage = VoiceMessage(); // Added for voice recording
  final AudioPlayer _audioPlayer = AudioPlayer();
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<void>? _completionSub;
  String? _playingMessageId;
  Duration _currentPosition = Duration.zero;

  String? _recieverProfilePic;
  UserModel? _receiverUser;
  bool _isReceiverOnline = false;
  String _lastSeenText = "Loading...";
  bool _isRecording = false; // Added for voice recording state
  bool _isUploadingVoice = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadReceiverData();
    _listenToMessagesAndMarkSeen();
    _authService.setUserOnline();
    _loadRecieverPic();
    _setupAudioPlayer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messageController.dispose(); // Added to prevent memory leaks
    _voiceMessage.dispose(); // Added to release recorder resources
    _positionSub?.cancel();
    _completionSub?.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || 
        state == AppLifecycleState.detached || 
        state == AppLifecycleState.inactive) {
      _authService.setUserOffline();
    } else if (state == AppLifecycleState.resumed) {
      _authService.setUserOnline();
    }
  }

  void _setupAudioPlayer() {
    _completionSub = _audioPlayer.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() {
        _playingMessageId = null;
        _currentPosition = Duration.zero;
      });
    });

    _positionSub = _audioPlayer.onPositionChanged.listen((pos) {
      if (!mounted || _playingMessageId == null) return;
      setState(() {
        _currentPosition = pos;
      });
    });
  }

  void _listenToMessagesAndMarkSeen() {
    final currentUserID = _authService.getCurrentUser()!.uid;
    List<String> ids = [currentUserID, widget.recieverID]..sort();
    String chatroomID = ids.join('_');

    FirebaseFirestore.instance
        .collection("chat_rooms")
        .doc(chatroomID)
        .collection("messages")
        .where('senderID', isEqualTo: widget.recieverID)
        .where('seen', isEqualTo: false)
        .snapshots()
        .listen((snapshot) async {
      for (var change in snapshot.docChanges) {
        if (change.type == DocumentChangeType.added || change.type == DocumentChangeType.modified) {
          await change.doc.reference.update({'seen': true});
        }
      }
    });
  }

  Future<void> _loadReceiverData() async {
    final doc = await FirebaseFirestore.instance
        .collection('users')
        .doc(widget.recieverID)
        .get();

    if (doc.exists && mounted) {
      final user = UserModel.fromMap(doc.data()!, doc.id);
      setState(() {
        _receiverUser = user;
        _recieverProfilePic = user.profilePicUrl;
        _isReceiverOnline = user.isOnline;
        _lastSeenText = user.isOnline ? "Online" : _formatLastSeen(user.lastSeen);
      });

      FirebaseFirestore.instance
          .collection('users')
          .doc(widget.recieverID)
          .snapshots()
          .listen((snapshot) {
        if (snapshot.exists && mounted) {
          final updatedUser = UserModel.fromMap(snapshot.data()!, snapshot.id);
          setState(() {
            _isReceiverOnline = updatedUser.isOnline;
            _lastSeenText = updatedUser.isOnline ? "Online" : _formatLastSeen(updatedUser.lastSeen);
          });
        }
      });
    }
  }

  String _formatLastSeen(Timestamp? timestamp) {
    if (timestamp == null) return "Last seen unknown";
    final now = DateTime.now();
    final date = timestamp.toDate();
    final diff = now.difference(date);

    if (diff.inMinutes < 1) return "Last seen just now";
    if (diff.inMinutes < 60) return "Last seen ${diff.inMinutes} min ago";
    if (diff.inHours < 24) return "Last seen ${diff.inHours} hr ago";
    return "Last seen ${DateFormat('MMM d').format(date)}";
  }

  Future<void> _loadRecieverPic() async {
    final doc = await FirebaseFirestore.instance
        .collection('users')
        .doc(widget.recieverID)
        .get();
    if (doc.exists && mounted) {
      setState(() {
        _recieverProfilePic = doc.data()?['profilePicUrl'];
      });
    }
  }

  void sendMessage() async {
    if (_messageController.text.isNotEmpty) {
      await _chatService.sendMessage(widget.recieverID, _messageController.text);
      _messageController.clear();
    }
  }

  // Added function to handle voice recording
  Future<void> _recordVoice() async {
    if (_isRecording) {
      setState(() => _isRecording = false);
      setState(() => _isUploadingVoice = true);
      try {
        final error = await _voiceMessage.stopAndSend(widget.recieverID);
        if (!mounted) return;
        if (error != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error)),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Message vocal envoyé")),
          );
        }
      } finally {
        if (mounted) setState(() => _isUploadingVoice = false);
      }
      return;
    }

    try {
      await _voiceMessage.startRecording();
      setState(() => _isRecording = true);
    } catch (e) {
      setState(() => _isRecording = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Unable to start recording: $e")),
      );
    }
  }

  Future<void> sendImageMessage(String receiverID) async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    await _chatService.sendImageMessage(receiverID, File(picked.path));
  }

  Future<void> sendFile(String receiverID) async {
    final result = await FilePicker.platform.pickFiles();
    if (result == null) return;
    await _chatService.sendFileMessage(receiverID, File(result.files.single.path!));
  }

  void _deleteChat() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Delete Chat"),
        content: const Text("Delete all messages?"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await _chatService.deleteChat(widget.recieverID);
      if (mounted) Navigator.pop(context);
    }
  }

  void _deleteMessage(String messageId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Delete Message"),
        content: const Text("Delete for everyone?"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      final currentUserID = _authService.getCurrentUser()!.uid;
      List<String> ids = [currentUserID, widget.recieverID]..sort();
      String chatroomID = ids.join('_');
      await FirebaseFirestore.instance
          .collection("chat_rooms")
          .doc(chatroomID)
          .collection("messages")
          .doc(messageId)
          .delete();
    }
  }

  Future<void> _deleteForMe(String messageId) async {
    final currentUserID = _authService.getCurrentUser()!.uid;
    List<String> ids = [currentUserID, widget.recieverID]..sort();
    String chatroomID = ids.join('_');
    await FirebaseFirestore.instance
        .collection("chat_rooms")
        .doc(chatroomID)
        .collection("messages")
        .doc(messageId)
        .update({
      'deletedFor': FieldValue.arrayUnion([currentUserID]),
    });
  }

  void _showDeleteOptions(String messageId, bool isMe) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (_) {
        return SafeArea(
          child: Wrap(
            children: [
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text("Delete for me"),
                onTap: () async {
                  Navigator.pop(context);
                  await _deleteForMe(messageId);
                },
              ),
              if (isMe)
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.red),
                  title: const Text("Delete for everyone"),
                  onTap: () {
                    Navigator.pop(context);
                    _deleteMessage(messageId);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  String _formatTimestamp(Timestamp timestamp) {
    return DateFormat('h:mm a').format(timestamp.toDate());
  }

  @override
  Widget build(BuildContext context) {
    final backgroundPath = ChatBackgroundTheme.of(context).chatBackgroundPath;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context), 
        ),
        title: Row(
        children: [
            CircleAvatar(
              backgroundImage: _recieverProfilePic != null && _recieverProfilePic!.isNotEmpty
                  ? NetworkImage(_recieverProfilePic!)
                  : null,
              child: _recieverProfilePic == null || _recieverProfilePic!.isEmpty
                  ? const Icon(Icons.person)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.recieverUsername,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _isReceiverOnline ? "Online" : _lastSeenText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: _isReceiverOnline ? Colors.green : Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.call),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => VoiceCall(
                    callerID: _authService.getCurrentUser()!.uid,
                    receiverID: widget.recieverID,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.videocam),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => VideoCall(
                    callerID: _authService.getCurrentUser()!.uid,
                    receiverID: widget.recieverID,
                  ),
                ),
              );
            },
          ),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'delete' ? _deleteChat() : null,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'delete', child: Text("Delete Chat")),
            ],
          ),
        ],
      ),
      body: Container(
        decoration:  BoxDecoration(
          image: DecorationImage(
            image: AssetImage(backgroundPath),
            fit: BoxFit.cover, 
          ),
        ),
        child: Column(
          children: [
            Expanded(child: _buildMessageList()),
            _buildUserInput(),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageList() {
    String senderID = _authService.getCurrentUser()!.uid;
    return StreamBuilder(
      stream: _chatService.getMessages(widget.recieverID, senderID),
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text("Error"));
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: Text("Loading..."));

        return ListView.builder(
          reverse: true,
          itemCount: snapshot.data!.docs.length,
          itemBuilder: (context, index) {
            final doc = snapshot.data!.docs[index];
            final message = Message.fromMap(doc.data() as Map<String, dynamic>);
            return _buildMessageItem(message, doc.id);
          },
        );
      },
    );
  }

  Widget _buildMessageItem(Message message, String messageId) {
    final String currentUserId = _authService.getCurrentUser()!.uid;
    if (message.deletedFor.contains(currentUserId)) {
      return const SizedBox.shrink();
    }
    final bool isMe = message.senderID == currentUserId;

    Widget bubble;

    if (message.isVoice) {
      bubble = _buildVoiceBubble(message, messageId);
    } else if (message.isImage) {
      bubble = _buildImageBubble(message.message);
    } else if (message.isFile) {
      final fileBase64 = message.message;
      bubble = _buildFileBubble(message.fileName, fileBase64);
    } else {
      bubble = ChatBubble(
        clipper: ChatBubbleClipper1(type: isMe ? BubbleType.sendBubble : BubbleType.receiverBubble),
        alignment: isMe ? Alignment.topRight : Alignment.topLeft,
        margin: const EdgeInsets.only(top: 5),
        backGroundColor: isMe ? Colors.blue.shade600 : Colors.grey.shade200,
        child: Text(
          message.message,
          style: TextStyle(color: isMe ? Colors.white : Colors.black87),
        ),
      );
    }

    return GestureDetector(
      onDoubleTap: () => _toggleHeart(messageId),
      onLongPress: () => _showDeleteOptions(messageId, isMe),
      child: Container(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                bubble,
                if (message.heartCount > 0)
                  Positioned(
                    bottom: 1,
                    right: isMe ? 1 : null,
                    left: isMe ? null : 5,
                    child: Transform.translate(
                      offset: const Offset(0, 8), 
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 0),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 6,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Row(
                            children: const [
                              Text('❤️', style: TextStyle(fontSize: 16)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: EdgeInsets.only(top: 2, bottom: 8, left: isMe ? 0 : 25, right: isMe ? 25 : 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatTimestamp(message.timestamp),
                    style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                  ),
                  if (isMe) 
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        message.seen ? Icons.done_all : Icons.done,
                        size: 14,
                        color: message.seen ? Colors.blue : Colors.grey,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toggleHeart(String messageId) async {
    await _chatService.toggleHeart(widget.recieverID, messageId);
  }

  Widget _buildImageBubble(String base64) {
    try {
      final imageData = base64.contains('|') ? base64.split('|')[1] : base64;
      return Container(
        constraints: const BoxConstraints(maxWidth: 250),
        margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 25),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: Image.memory(base64Decode(imageData), fit: BoxFit.cover),
        ),
      );
    } catch (e) {
      return const Text("Image error");
    }
  }

  Widget _buildFileBubble(String? fileName, String base64Data) {
    return GestureDetector(
      onTap: () async {
        try {
          if (!mounted) return; // Fix for BuildContext warning
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Downloading file...")),
          );

          final bytes = base64Decode(base64Data.contains('|') ? base64Data.split('|')[1] : base64Data);
          final dir = await getDownloadsDirectory() ?? await getTemporaryDirectory();
          final filePath = '\${dir.path}/\$fileName';
          final file = File(filePath);
          await file.writeAsBytes(bytes);

          if (!mounted) return; // Fix for BuildContext warning
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          if (!mounted) return; // Fix for BuildContext warning
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text("File saved!"),
              action: SnackBarAction(
                label: "Open",
                onPressed: () => OpenFile.open(filePath),
              ),
            ),
          );
        } catch (e) {
          if (!mounted) return; // Fix for BuildContext warning
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Download failed: \$e")),
          );
        }
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 25),
        decoration: BoxDecoration(
          color: Colors.blueGrey.shade600,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.file_copy, color: Colors.white, size: 28),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    fileName ?? "File",
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    "Tap to download",
                    style: TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(Icons.download_rounded, color: Colors.white70, size: 22),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceBubble(Message message, String messageId) {
    final isPlaying = _playingMessageId == messageId;
    final totalDuration = message.voiceDuration != null
        ? Duration(milliseconds: message.voiceDuration!)
        : Duration.zero;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 25),
      decoration: BoxDecoration(
        color: Colors.blueGrey.shade700,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(isPlaying ? Icons.pause_circle : Icons.play_circle, color: Colors.white),
            onPressed: () => _toggleVoicePlayback(message, messageId),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Voice message",
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                _formatVoiceDuration(isPlaying ? _currentPosition : Duration.zero, totalDuration),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _toggleVoicePlayback(Message message, String messageId) async {
    final url = message.voiceUrl;
    if (url == null || url.isEmpty) return;

    if (_playingMessageId == messageId) {
      await _audioPlayer.stop();
      setState(() {
        _playingMessageId = null;
        _currentPosition = Duration.zero;
      });
      return;
    }

    await _audioPlayer.stop();
    setState(() {
      _playingMessageId = messageId;
      _currentPosition = Duration.zero;
    });

    await _audioPlayer.play(UrlSource(url));
  }

  String _formatVoiceDuration(Duration current, Duration total) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final currentText = "${twoDigits(current.inMinutes.remainder(60))}:${twoDigits(current.inSeconds.remainder(60))}";
    final totalText = total == Duration.zero
        ? "--:--"
        : "${twoDigits(total.inMinutes.remainder(60))}:${twoDigits(total.inSeconds.remainder(60))}";
    return "$currentText / $totalText";
  }

  Widget _buildUserInput() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.92),
        border: Border(
          top: BorderSide(color: Colors.black.withOpacity(0.08), width: 0.5),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            onTap: _isUploadingVoice ? null : _recordVoice,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: _isUploadingVoice
                  ? const SizedBox(
                      key: ValueKey("uploading"),
                      height: 45,
                      width: 45,
                      child: Padding(
                        padding: EdgeInsets.all(10),
                        child: CircularProgressIndicator(strokeWidth: 2.6),
                      ),
                    )
                  : AnimatedScale(
                      key: ValueKey("recorder"),
                      scale: _isRecording ? 1.2 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      child: Container(
                        height: 45,
                        width: 45,
                        decoration: BoxDecoration(
                          color: _isRecording ? Colors.red : Colors.grey.shade800,
                          shape: BoxShape.circle,
                          boxShadow: [
                            if (_isRecording)
                              BoxShadow(
                                color: Colors.red.withAlpha(102),
                                blurRadius: 12,
                                spreadRadius: 3,
                              )
                          ],
                        ),
                        child: Icon(
                          _isRecording ? Icons.stop : Icons.mic,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            icon: Icon(Icons.more_vert, color: Colors.grey.shade800),
            onSelected: (value) {
              if (value == 'photo') {
                sendImageMessage(widget.recieverID);
              } else if (value == 'file') {
                sendFile(widget.recieverID);
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'photo',
                child: Row(
                  children: const [
                    Icon(Icons.photo, size: 20),
                    SizedBox(width: 8),
                    Text("Photo"),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'file',
                child: Row(
                  children: const [
                    Icon(Icons.attach_file, size: 20),
                    SizedBox(width: 8),
                    Text("Fichier"),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.black.withOpacity(0.08)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.05),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: TextField(
                controller: _messageController,
                textAlignVertical: TextAlignVertical.center,
                style: const TextStyle(color: Colors.black87, height: 1.3),
                textCapitalization: TextCapitalization.sentences,
                cursorColor: Colors.blueGrey,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                onSubmitted: (_) => sendMessage(),
                decoration: const InputDecoration(
                  hintText: "Message...",
                  hintStyle: TextStyle(color: Colors.black45),
                  border: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: sendMessage,
            child: Container(
              height: 45,
              width: 45,
              decoration: const BoxDecoration(
                color: Colors.deepPurple,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.send, color: Colors.white, size: 22),
            ),
          ),
        ],
      ),
    );
  }
}
