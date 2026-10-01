import 'package:file_picker/file_picker.dart';
import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'api_client.dart';
import 'markdown_math.dart';
import 'markdown_utils.dart';

class ChatMessage {
  final String content;
  final bool isUser;
  final bool streaming;

  ChatMessage({required this.content, required this.isUser, this.streaming = false});
}

class ChatSession {
  final int id;
  final String title;
  final List<ChatMessage> messages;
  final DateTime updatedAt;

  ChatSession({
    required this.id,
    required this.title,
    required this.messages,
    required this.updatedAt,
  });
}

class UserModel {
  final dynamic id;
  final String name;
  final String email;
  final String? avatarUrl;
  final String? token;
  final String? provider; // 'email', 'google', 'apple', or null for legacy users

  UserModel({
    required this.id,
    required this.name,
    required this.email,
    this.avatarUrl,
    this.token,
    this.provider,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'],
      name: (json['name'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      avatarUrl: json['avatar_url'] as String?,
      token: json['token'] as String?,
      provider: json['provider'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'email': email,
      'avatar_url': avatarUrl,
      if (token != null) 'token': token,
      if (provider != null) 'provider': provider,
    };
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  static const String _userPrefsKey = 'labadain_user_v2';
    // File picker state
    String? _selectedFileName;
    String? _selectedFilePath;
    int? _selectedFileSize;
    String? _fileError;

    Future<void> _sendWithFile() async {
      final text = _controller.text.trim();
      if ((text.isEmpty && _selectedFilePath == null) || _sending) return;
      if (_user == null) {
        _showAuthSheet();
        return;
      }
      // If there's no file selected, fall back to the regular text-only send logic.
      if (_selectedFilePath == null) {
        await _send();
        return;
      }
      // Prepare the new user message and the full messages array (web-like)
      final userMsg = ChatMessage(content: text, isUser: true);
      final newMsgs = [..._messages, if (text.isNotEmpty) userMsg];
      setState(() {
        _sending = true;
        _cancelledByUser = false;
        _statusPhase = 'prosesa';
        if (text.isNotEmpty) {
          _messages.add(userMsg);
        }
        _controller.clear();
      });
      _startStatusTimers();
      _scrollToBottom();
      try {
        int assistantIndex = _messages.length;
        setState(() {
          _messages.add(ChatMessage(content: '', isUser: false, streaming: true));
        });
        final apiBase = ApiClient.baseUrl; // Keep in sync with ApiClient
        if (_selectedFilePath != null) {
          final uri = Uri.parse('$apiBase/chat/upload');
          final request = await HttpClient().postUrl(uri);
          final file = File(_selectedFilePath!);
          final fileStream = file.openRead();
          final fileLength = await file.length();
          final boundary = '----LabadainFormBoundary${DateTime.now().millisecondsSinceEpoch}';
          request.headers.set('Content-Type', 'multipart/form-data; boundary=$boundary');

          // Compose multipart body
          final messagesJson = jsonEncode(newMsgs.map((m) => {
            'role': m.isUser ? 'user' : 'assistant',
            'content': m.content,
          }).toList());
          final forceSearch = _webSearchSelected ? 'true' : 'false';
          final bodyStart = '--$boundary\r\n'
              'Content-Disposition: form-data; name="input_text"\r\n\r\n$text\r\n'
              '--$boundary\r\n'
              'Content-Disposition: form-data; name="messages"\r\n\r\n$messagesJson\r\n'
              '--$boundary\r\n'
              'Content-Disposition: form-data; name="force_search"\r\n\r\n$forceSearch\r\n'
              '--$boundary\r\n'
              'Content-Disposition: form-data; name="file"; filename="${_selectedFileName ?? 'file.txt'}"\r\n'
              'Content-Type: application/octet-stream\r\n\r\n';
          final bodyEnd = '\r\n--$boundary--\r\n';

          final bodyStartBytes = utf8.encode(bodyStart);
          final bodyEndBytes = utf8.encode(bodyEnd);

          final totalLength = bodyStartBytes.length + fileLength + bodyEndBytes.length;
          request.headers.set('Content-Length', totalLength.toString());

          request.add(bodyStartBytes);
          await for (var chunk in fileStream) {
            request.add(chunk);
          }
          request.add(bodyEndBytes);

          final response = await request.close();
          final decoder = utf8.decoder;
          String buffer = '';
          String content = '';
          bool streamEnded = false;

          await for (var data in response.transform(decoder)) {
            buffer += data;
            while (!streamEnded) {
              // Find the next event delimiter (\n\n or \r\n\r\n)
              int idxLF = buffer.indexOf('\n\n');
              int idxCRLF = buffer.indexOf('\r\n\r\n');
              int eventEndIndex = -1;
              int delimiterLength = 0;
              if (idxLF != -1 && (idxCRLF == -1 || idxLF < idxCRLF)) {
                eventEndIndex = idxLF;
                delimiterLength = 2;
              } else if (idxCRLF != -1) {
                eventEndIndex = idxCRLF;
                delimiterLength = 4;
              }
              if (eventEndIndex == -1) break;

              final rawEvent = buffer.substring(0, eventEndIndex);
              buffer = buffer.substring(eventEndIndex + delimiterLength);

              final lines = rawEvent.split(RegExp(r'\r?\n'));
              String? eventType;
              final dataLines = <String>[];
              for (final line in lines) {
                if (line.startsWith('event: ')) {
                  eventType = line.substring(7).trim();
                } else if (line.startsWith('data: ')) {
                  dataLines.add(line.substring(6));
                }
              }
              final data = dataLines.join('\n');
              if (eventType == 'end') {
                streamEnded = true;
                break;
              }
              if (data.isNotEmpty && data != '[DONE]') {
                // Typewriter-style reveal: append characters one by one
                for (final ch in data.characters) {
                  content += ch;
                  setState(() {
                    _messages[assistantIndex] = ChatMessage(content: content, isUser: false, streaming: true);
                  });
                  await Future.delayed(const Duration(milliseconds: 15));
                }
              }
            }
          }
          setState(() {
            _messages[assistantIndex] = ChatMessage(content: content, isUser: false, streaming: false);
          });
          // Save chat history using the same logic as text-only chats
          _updateHistoryFromMessages();
          // Clear file after send
          setState(() {
            _selectedFileName = null;
            _selectedFilePath = null;
            _selectedFileSize = null;
          });
        } else {
          // Fallback to text-only send (existing logic)
          // ...existing code for streaming, assistant response, etc...
        }
      } catch (e) {
        if (!mounted || _cancelledByUser) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('La konsege hetan resposta: $e')),
        );
      } finally {
        if (!mounted) return;
        if (!_cancelledByUser) {
          setState(() {
            _sending = false;
            _statusPhase = 'prosesa';
          });
        }
      }
    }
  final _messages = <ChatMessage>[];
  final _chatHistory = <ChatSession>[];
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _api = ApiClient();
  final GlobalKey _toolButtonKey = GlobalKey();
  UserModel? _user;
  bool _configOpen = false;
  bool _sending = false;
  bool _webSearchSelected = false;
  String _statusPhase = 'prosesa';
  Timer? _analizaTimer;
  Timer? _finalizaTimer;
  bool _cancelledByUser = false;
  int? _currentChatId;
  final int _nextChatId = 1;
  final Set<int> _likedMessages = {};
  final Set<int> _dislikedMessages = {};
  final Set<int> _copiedMessages = {};

  @override
  void initState() {
    super.initState();
    _loadStoredUser();
  }

  @override
  void dispose() {
    _analizaTimer?.cancel();
    _finalizaTimer?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadStoredUser() async {
    final prefs = await SharedPreferences.getInstance();
    // Use a new key so we ignore any stale users from previous
    // databases or backend instances.
    final stored = prefs.getString(_userPrefsKey);
    if (stored == null) return;
    try {
      final data = jsonDecode(stored) as Map<String, dynamic>;
      final user = UserModel.fromJson(data);
      setState(() {
        _user = user;
      });
      // Load chat history from backend after user is loaded
      _loadChatHistoryFromBackend(user.id);
    } catch (_) {
      // Ignore corrupt data.
    }
  }

  Future<void> _loadChatHistoryFromBackend(dynamic userId) async {
    try {
      final chats = await _api.fetchChatHistory(userId is int ? userId : int.tryParse(userId.toString()) ?? 0);
      final history = chats.map((c) {
        final messages = (c['messages'] as List<dynamic>? ?? []).map((m) => ChatMessage(
          content: m['content'] ?? '',
          isUser: m['role'] == 'user',
        )).toList();
        return ChatSession(
          id: c['id'] as int,
          title: c['title'] as String? ?? '',
          messages: messages,
          updatedAt: DateTime.fromMillisecondsSinceEpoch((c['updatedAt'] as int? ?? 0)),
        );
      }).toList();
      setState(() {
        _chatHistory
          ..clear()
          ..addAll(history);
      });
    } catch (e) {
      // Optionally handle error (e.g., show a message)
    }
  }

  Future<void> _saveUser(UserModel? user) async {
    final prefs = await SharedPreferences.getInstance();
    if (user == null) {
      await prefs.remove('labadain_user');
      await prefs.remove(_userPrefsKey);
    } else {
      await prefs.setString(_userPrefsKey, jsonEncode(user.toJson()));
    }
  }

  void _startStatusTimers() {
    _analizaTimer?.cancel();
    _finalizaTimer?.cancel();

    _statusPhase = 'prosesa';

    _analizaTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted || !_sending) return;
      setState(() {
        _statusPhase = 'analiza';
      });
    });

    _finalizaTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || !_sending) return;
      setState(() {
        _statusPhase = 'finaliza';
      });
    });
  }

  void _showToolMenu() async {
    final buttonContext = _toolButtonKey.currentContext;
    if (buttonContext == null) return;

    final box = buttonContext.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;

    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem<String>(
          value: 'Peskiza Web',
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              const Icon(
                Icons.public,
                size: 18,
                color: Color(0xFF20B8CD),
              ),
              const SizedBox(width: 8),
              const Text('Peskiza Web'),
              if (_webSearchSelected) ...[
                const SizedBox(width: 8),
                const Icon(
                  Icons.check,
                  size: 16,
                  color: Color(0xFF20B8CD),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    if (!mounted) return;
    if (selected == 'Peskiza Web') {
      setState(() {
        _webSearchSelected = !_webSearchSelected;
      });
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;

    if (_user == null) {
      _showAuthSheet();
      return;
    }

    setState(() {
      _sending = true;
      _cancelledByUser = false;
      _statusPhase = 'prosesa';
      _messages.add(ChatMessage(content: text, isUser: true));
      _controller.clear();
    });

    _startStatusTimers();
    _scrollToBottom();

    // Prepare full message history for the backend, like the web frontend.
    // This ensures the model sees previous turns and can remember context.
    final messagesForBackend = _messages
        .map((m) => {
              'role': m.isUser ? 'user' : 'assistant',
              'content': m.content,
            })
        .toList();

    try {
      // Add a placeholder assistant message for streaming content.
      setState(() {
        _messages.add(ChatMessage(content: '', isUser: false, streaming: true));
      });
      final assistantIndex = _messages.length - 1;

      var content = '';
      bool streamEnded = false;
      // Start a timeout that only shows a SnackBar if the response
      // takes too long, without cancelling the underlying stream.
      Future.delayed(const Duration(seconds: 30), () {
        if (!mounted || _cancelledByUser || streamEnded) return;
        // ScaffoldMessenger.of(context).showSnackBar(
          //const SnackBar(
          //  content: Text(''), // Timeout: Servidor la responde. Favór koko filafali iha minutu balu nia laran.
          //),
        // );
      });

      // Consume the streaming response to completion.
      await for (final chunk in _api.streamMessage(messagesForBackend, forceSearch: _webSearchSelected)) {
        if (!mounted || _cancelledByUser) return;
        // Typewriter-style reveal, character by character.
        for (final ch in chunk.split('')) {
          if (!mounted || _cancelledByUser) return;
          content += ch;
          setState(() {
            _messages[assistantIndex] = ChatMessage(
              content: content,
              isUser: false,
              streaming: true,
            );
          });
          _scrollToBottom();
          await Future.delayed(const Duration(milliseconds: 15));
        }
      }

      streamEnded = true;

      if (!mounted || _cancelledByUser) return;
      setState(() {
        _messages[assistantIndex] = ChatMessage(
          content: _messages[assistantIndex].content,
          isUser: false,
          streaming: false,
        );
        _updateHistoryFromMessages();
      });
    } catch (e) {
      if (!mounted || _cancelledByUser) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('La konsege hetan resposta. Favór hare koneksaun internet no koko fali.'),
        ),
      );
    } finally {
      if (!mounted) return;
      if (!_cancelledByUser) {
        setState(() {
          _sending = false;
          _statusPhase = 'prosesa';
        });
      }
    }
  }

  void _cancelGeneration() {
    if (!_sending) return;

    _cancelledByUser = true;
    _analizaTimer?.cancel();
    _finalizaTimer?.cancel();
    _api.cancelCurrentStream();

    if (!mounted) return;
    setState(() {
      _sending = false;
      _statusPhase = 'prosesa';
      if (_messages.isNotEmpty) {
        final last = _messages.last;
        if (!last.isUser && last.streaming) {
          _messages[_messages.length - 1] = ChatMessage(
            content: last.content,
            isUser: false,
            streaming: false,
          );
        }
      }
    });
  }

  void _updateHistoryFromMessages() {
    if (_messages.isEmpty || _user == null) return;

    ChatMessage? firstUser;
    for (final m in _messages) {
      if (m.isUser && m.content.trim().isNotEmpty) {
        firstUser = m;
        break;
      }
    }

    if (firstUser == null) return;

    final rawTitle = firstUser.content.trim();
    if (rawTitle.isEmpty) return;

    final title = rawTitle.length > 40 ? '${rawTitle.substring(0, 40)}…' : rawTitle;
    final now = DateTime.now();

    // Prepare messages for backend
    final messagesForBackend = _messages
        .map((m) => {
              'role': m.isUser ? 'user' : 'assistant',
              'content': m.content,
            })
        .toList();

    // Save to backend (mirror web saveChat behavior).
    // For a new chat, _currentChatId will be null so we send no chat_id;
    // the backend will create a new chat and return its id.
    _api
        .saveChatHistory(
          userId: _user!.id is int ? _user!.id : int.tryParse(_user!.id.toString()) ?? 0,
          chatId: _currentChatId,
          messages: messagesForBackend,
        )
        .then((resp) {
	      final chatId = ((resp['chat_id'] as int?) ?? _currentChatId)!;
      final updatedAtMs = resp['updated_at'] as int?;
      final updatedAt = updatedAtMs != null
          ? DateTime.fromMillisecondsSinceEpoch(updatedAtMs)
          : now;
      final storedMessages = (resp['messages'] as List<dynamic>? ?? [])
          .map((m) => ChatMessage(
                content: m['content'] ?? '',
                isUser: m['role'] == 'user',
              ))
          .toList();
      setState(() {
        final existingIndex = _chatHistory.indexWhere((c) => c.id == chatId);
        final updatedSession = ChatSession(
          id: chatId,
          title: title,
          messages: storedMessages,
          updatedAt: updatedAt,
        );
        if (existingIndex != -1) {
          _chatHistory.removeAt(existingIndex);
        }
        _chatHistory.insert(0, updatedSession);
        _currentChatId = chatId;
      });
    }).catchError((e) {
      if (!mounted) return;
      // On save error, behave like the web app: keep the user logged in
      // and just surface the error.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('La konsege rai chat iha banku-dadus. Ita bele koko filafali iha minutu balu nia laran.'),
        ),
      );
    });
  }

  void _startNewChat() {
    setState(() {
      _messages.clear();
      _currentChatId = null;
      _likedMessages.clear();
      _dislikedMessages.clear();
      _copiedMessages.clear();
    });
  }

  Future<void> _openExternalLink(String url) async {
    if (await canLaunchUrlString(url)) {
      await launchUrlString(url, mode: LaunchMode.externalApplication);
    }
  }

  void _showAuthSheet() {
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (ctx) {
        final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Material(
                  color: const Color(0xFF1A1A1A),
                  borderRadius: BorderRadius.circular(16),
                  child: _AuthSheet(
                    api: _api,
                    onLoginSuccess: _handleAuthLoginSuccess,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
  
  Future<void> _handleAuthLoginSuccess(UserModel user) async {
    await _saveUser(user);
    if (!mounted) return;
    setState(() {
      _user = user;
    });
    _loadChatHistoryFromBackend(user.id);
  }

  Widget _buildMainMenuContent(BuildContext drawerContext) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Labadain Timor-Leste',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () {
                    Navigator.of(drawerContext).pop();
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF2A2A2A)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  backgroundColor: const Color(0xFF0D0D0D),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: () {
                  Navigator.of(drawerContext).pop();
                  _startNewChat();
                },
                child: const Text(
                  'Konversa Foun',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.only(bottom: 8.0),
              child: Text(
                'LABADAIN-NIA PRODUTU SELUK',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF9CA3AF),
                  letterSpacing: 0.5,
                ),
              ),
            ),
            const SizedBox(height: 2),
            _ExternalLinkRow(
              icon: Icons.chat_bubble_outline,
              label: 'Labadain R361',
              onTap: () => _openExternalLink('https://old.labadain.com'),
            ),
            const SizedBox(height: 2),
            _ExternalLinkRow(
              icon: Icons.travel_explore,
              label: 'Labadain Search',
              onTap: () => _openExternalLink('https://search.labadain.com'),
            ),
            const SizedBox(height: 2),
            _ExternalLinkRow(
              icon: Icons.article_outlined,
              label: 'Timor News',
              onTap: () => _openExternalLink('https://www.timornews.tl'),
            ),
            if (_chatHistory.isNotEmpty) ...[
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(top: 4.0),
                child: Text(
                  'ITA-NIA KONVERSA SIRA',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF9CA3AF),
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: ListView.builder(
                  itemCount: _chatHistory.length,
                  itemBuilder: (context, index) {
                    final chat = _chatHistory[index];
                    final isCurrent = chat.id == _currentChatId;
                    final date = chat.updatedAt;
                    final dateLabel =
                        '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

                    bool showDelete = false;
                    return StatefulBuilder(
                      builder: (context, setStateSB) {
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _messages
                                ..clear()
                                ..addAll(chat.messages);
                              _currentChatId = chat.id;
                              _likedMessages.clear();
                              _dislikedMessages.clear();
                              _copiedMessages.clear();
                            });
                            Navigator.of(drawerContext).pop();
                          },
                          onLongPress: () {
                            setStateSB(() {
                              showDelete = true;
                            });
                          },
                          onTapUp: (_) {
                            setStateSB(() {
                              showDelete = false;
                            });
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 2),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: isCurrent ? const Color(0xFF2A2A2A) : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        chat.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        dateLabel,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF9CA3AF),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (showDelete)
                                  IconButton(
                                    iconSize: 18,
                                    padding: const EdgeInsets.all(4),
                                    constraints: const BoxConstraints(),
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: Color(0xFF9CA3AF),
                                    ),
                                    onPressed: () async {
                                      final confirm = await showDialog<bool>(
                                        context: drawerContext,
                                        builder: (context) {
                                          return AlertDialog(
                                            backgroundColor: const Color(0xFF0D0D0D),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(16),
                                            ),
                                            title: const Text(
                                              'Labadain LIX-R361',
                                              style: TextStyle(color: Colors.white),
                                            ),
                                            content: const Text(
                                              "Ita-boot hakarak apaga tiha konversa ida-ne'e?",
                                              style: TextStyle(color: Color(0xFF9CA3AF)),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () => Navigator.of(context).pop(false),
                                                child: const Text('Lae'),
                                              ),
                                              TextButton(
                                                onPressed: () => Navigator.of(context).pop(true),
                                                child: const Text('Apaga'),
                                              ),
                                            ],
                                          );
                                        },
                                      );

                                      if (confirm == true && mounted) {
                                        // Call backend to delete chat
                                        try {
                                          final userId = _user?.id is int
                                              ? _user!.id as int
                                              : int.tryParse(_user?.id.toString() ?? '') ?? 0;
                                          await _api.deleteChat(userId: userId, chatId: chat.id);
                                          setState(() {
                                            _chatHistory.removeAt(index);
                                            if (_currentChatId == chat.id) {
                                              _messages.clear();
                                              _currentChatId = null;
                                            }
                                          });
                                        } catch (e) {
                                          // Optionally show error to user
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              content: Text('La konsege apaga konversa. Favór koko filafali iha minutu balu nia laran.'),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ] else ...[
              const Spacer(),
            ],
            const SizedBox(height: 26),
            if (_user != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      setState(() {
                        _configOpen = !_configOpen;
                      });
                    },
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                        width: 32,
                        height: 32,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [Color(0xFF20B8CD), Color(0xFF1BA5BA)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        alignment: Alignment.center,
                        child: (_user!.avatarUrl != null && _user!.avatarUrl!.isNotEmpty)
                            ? Image.network(
                                _user!.avatarUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) {
                                  return Text(
                                    _user!.name.isNotEmpty
                                        ? _user!.name[0].toUpperCase()
                                        : 'U',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  );
                                },
                              )
                            : Text(
                                _user!.name.isNotEmpty
                                    ? _user!.name[0].toUpperCase()
                                    : 'U',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _user!.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                              ),
                              const Text(
                                'Konfigurasaun',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF9CA3AF),
                                ),
                              ),
                            ],
                          ),
                        ),
                        AnimatedRotation(
                          duration: const Duration(milliseconds: 200),
                          turns: _configOpen ? 0.5 : 0.0,
                          child: const Icon(
                            Icons.keyboard_arrow_down,
                            size: 20,
                            color: Color(0xFF9CA3AF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedCrossFade(
                    firstChild: const SizedBox.shrink(),
                    secondChild: const SizedBox(height: 8),
                    crossFadeState: _configOpen
                        ? CrossFadeState.showSecond
                        : CrossFadeState.showFirst,
                    duration: const Duration(milliseconds: 150),
                  ),
                  if (_configOpen)
                    Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_user?.provider == 'apple')
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            if (_user == null) return;
                            final controller = TextEditingController(text: _user!.name);
                            final newName = await showDialog<String>(
                              context: drawerContext,
                              builder: (context) {
                                return AlertDialog(
                                  backgroundColor: const Color(0xFF0D0D0D),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  title: const Text(
                                    'Troka ita-nia naran',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                  content: TextField(
                                    controller: controller,
                                    style: const TextStyle(color: Colors.white),
                                    decoration: const InputDecoration(
                                      hintText: 'Naran',
                                      hintStyle: TextStyle(color: Color(0xFF6B7280)),
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.of(context).pop(),
                                      child: const Text('Kansela'),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.of(context).pop(controller.text.trim()),
                                      child: const Text('Troka'),
                                    ),
                                  ],
                                );
                              },
                            );
                            if (newName == null) return;
                            final trimmed = newName.trim();
                            if (trimmed.isEmpty || trimmed == _user!.name) return;

                            final confirm = await showDialog<bool>(
                              context: drawerContext,
                              builder: (context) {
                                return AlertDialog(
                                  backgroundColor: const Color(0xFF0D0D0D),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  title: const Text(
                                    'Labadain LIX-R361',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                  content: Text(
                                    "Ita-boot hakarak troka ita-nia naran ba '$trimmed'?",
                                    style: const TextStyle(color: Color(0xFF9CA3AF)),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.of(context).pop(false),
                                      child: const Text('Lae'),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.of(context).pop(true),
                                      child: const Text('Loos'),
                                    ),
                                  ],
                                );
                              },
                            );
                            if (confirm != true) return;

                            final token = _user!.token;
                            if (token == null || token.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('La hetan token atu atualiza profil. Favór halo login fali.'),
                                ),
                              );
                              return;
                            }

                            try {
                              final userId = _user!.id is int
                                  ? _user!.id as int
                                  : int.tryParse(_user!.id.toString()) ?? 0;
                              final updated = await _api.updateProfile(
                                userId: userId,
                                token: token,
                                name: trimmed,
                              );
                              final updatedUser = UserModel.fromJson(updated);
                              setState(() {
                                _user = updatedUser;
                              });
                              await _saveUser(updatedUser);
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Profil atualiza ho susesu.'),
                                ),
                              );
                            } on ApiException catch (e) {
                              final detail = e.body != null ? e.body!['detail'] as String? : null;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(detail ?? e.message),
                                ),
                              );
                            } catch (_) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('La konsege atualiza profil. Favór koko fali kiik depois.'),
                                ),
                              );
                            }
                          },
                          child: const Text(
                            'Troka naran',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                          foregroundColor: const Color(0xFF9CA3AF),
                        ),
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: drawerContext,
                            builder: (context) {
                              return AlertDialog(
                                backgroundColor: const Color(0xFF0D0D0D),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                title: const Text(
                                  'Labadain LIX-R361',
                                  style: TextStyle(color: Colors.white),
                                ),
                                content: const Text(
                                  'Ita-boot hakarak sai hosi Labadain LIX-R361?',
                                  style: TextStyle(color: Color(0xFF9CA3AF)),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.of(context).pop(false),
                                    child: const Text('Lae'),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.of(context).pop(true),
                                    child: const Text('Loos'),
                                  ),
                                ],
                              );
                            },
                          );
                          if (confirm == true) {
                            setState(() {
                              _user = null;
                              _chatHistory.clear();
                              _messages.clear();
                              _currentChatId = null;
                            });
                            await _saveUser(null);
                            Navigator.of(drawerContext).pop();
                          }
                        },
                        child: const Text(
                          'Sai (logout)',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                          foregroundColor: Colors.redAccent,
                        ),
                        onPressed: () async {
                          final token = _user!.token;
                          if (token == null || token.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('La hetan token atu apaga konta. Favór halo login fali.'),
                              ),
                            );
                            return;
                          }

                          final confirm = await showDialog<bool>(
                            context: drawerContext,
                            builder: (context) {
                              return AlertDialog(
                                backgroundColor: const Color(0xFF0D0D0D),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                title: const Text(
                                  'Labadain LIX-R361',
                                  style: TextStyle(color: Colors.white),
                                ),
                                content: const Text(
                                  'Ita-boot hakarak apaga tiha ita-nia konta Labadain? Operasaun ida-ne\'e labele anula fali.',
                                  style: TextStyle(color: Color(0xFF9CA3AF)),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.of(context).pop(false),
                                    child: const Text('Lae'),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.of(context).pop(true),
                                    child: const Text('Apaga'),
                                  ),
                                ],
                              );
                            },
                          );

                          if (confirm == true) {
                            try {
                              final userId = _user!.id is int
                                  ? _user!.id as int
                                  : int.tryParse(_user!.id.toString()) ?? 0;
                              await _api.deleteAccount(
                                userId: userId,
                                token: token,
                              );
                              setState(() {
                                _user = null;
                                _chatHistory.clear();
                                _messages.clear();
                                _currentChatId = null;
                              });
                              await _saveUser(null);
                              Navigator.of(drawerContext).pop();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Konta apaga ho susesu.'),
                                ),
                              );
                            } on ApiException catch (e) {
                              final detail = e.body != null ? e.body!['detail'] as String? : null;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(detail ?? e.message),
                                ),
                              );
                            } catch (_) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('La konsege apaga konta. Favór koko filafali iha minutu balu nia laran.'),
                                ),
                              );
                            }
                          }
                        },
                        child: const Text(
                          'Apaga konta',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              )
            else
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF2A2A2A)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    backgroundColor: const Color(0xFF0D0D0D),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  onPressed: () {
                    Navigator.of(drawerContext).pop();
                    _showAuthSheet();
                  },
                  child: const Text(
                    'Login',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      drawer: Drawer(
        backgroundColor: const Color(0xFF0D0D0D),
        child: Builder(
          builder: (drawerContext) => _buildMainMenuContent(drawerContext),
        ),
      ),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D0D0D),
        elevation: 0,
        centerTitle: false,
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'Labadain LIX-R361',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: 2),
            Text(
              'Hafasil ita-nia moris',
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey,
              ),
            ),
          ],
        ),
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu, color: Colors.white),
            onPressed: () {
              setState(() {
                _configOpen = false;
              });
              Scaffold.of(context).openDrawer();
            },
          ),
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: () {
          FocusScope.of(context).unfocus();
        },
        child: SafeArea(
          child: Column(
            children: [
            Expanded(
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF0D0D0D),
                ),
                child: _messages.isEmpty
                  ? const _WelcomeView()
                  : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final msg = _messages[index];

                          if (msg.isUser) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF444654),
                                        borderRadius: BorderRadius.circular(16).copyWith(
                                          bottomLeft: const Radius.circular(16),
                                          bottomRight: const Radius.circular(4),
                                        ),
                                        border: Border.all(
                                          color: const Color(0xFF1E293B),
                                        ),
                                      ),
                                      child: Text(
                                        msg.content,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                          height: 1.5,
                                        ),
                                        textAlign: TextAlign.start,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }

                          // Assistant message: render markdown directly on background (no bubble).
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Flexible(
                                  child: msg.streaming && msg.content.isEmpty
                                      ? _buildStatusIndicator()
                                      : DefaultTextStyle(
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            height: 1.5,
                                          ),
                                          textAlign: TextAlign.start,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              MarkdownBody(
                                                data: joinLinesAfterColon(msg.content),
                                                softLineBreak: true,
                                                inlineSyntaxes: mathInlineSyntaxes,
                                                builders: mathBuilders,
                                                onTapLink: (text, href, title) async {
                                                  if (href == null || href.isEmpty) return;
                                                  try {
                                                    await launchUrlString(
                                                      href,
                                                      mode: LaunchMode.externalApplication,
                                                    );
                                                  } catch (_) {
                                                    // Silently ignore if the URL cannot be opened.
                                                  }
                                                },
                                                styleSheet: MarkdownStyleSheet.fromTheme(
                                                  Theme.of(context),
                                                ).copyWith(
                                                  p: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 15,
                                                    height: 1.5,
                                                  ),
                                                  a: const TextStyle(
                                                    color: Color(0xFF20B8CD),
                                                    decoration: TextDecoration.underline,
                                                  ),
                                                ),
                                              ),
                                              if (!msg.streaming && msg.content.trim().isNotEmpty)
                                                const SizedBox(height: 8),
                                              if (!msg.streaming && msg.content.trim().isNotEmpty)
                                                _buildMessageActions(index, msg.content),
                                            ],
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
              _buildInputArea(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInputArea(ThemeData theme) {
    return Container(
      color: const Color(0xFF0D0D0D),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A1A),
                borderRadius: BorderRadius.circular(20),
              ),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _controller,
                    minLines: 1,
                    maxLines: 4,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                    decoration: const InputDecoration(
                      hintText: 'Husu Labadain iha-ne\'e...',
                      hintStyle: TextStyle(color: Color(0xFF6B7280), fontSize: 14),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                  const SizedBox(height: 10),
                  if (_selectedFileName != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6.0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                _selectedFileName!,
                                style: const TextStyle(
                                  color: Color(0xFF20B8CD),
                                  fontSize: 12,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(
                                Icons.close,
                                size: 16,
                                color: Color(0xFF9CA3AF),
                              ),
                              onPressed: () {
                                setState(() {
                                  _selectedFileName = null;
                                  _selectedFilePath = null;
                                  _selectedFileSize = null;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            // File picker button - icon only, like web clip tool
                            GestureDetector(
                              onTap: () async {
                                final result = await FilePicker.platform.pickFiles();
                                if (result != null && result.files.isNotEmpty) {
                                  final file = result.files.first;
                                  if (file.size > 256 * 1024) {
                                    setState(() {
                                      _fileError = 'Ita-nia fixeiru la karrega ho susesu tanba tamañu liu 256KB.';
                                      _selectedFileName = null;
                                      _selectedFilePath = null;
                                      _selectedFileSize = null;
                                    });
                                  } else {
                                    setState(() {
                                      _fileError = null;
                                      _selectedFileName = file.name;
                                      _selectedFilePath = file.path;
                                      _selectedFileSize = file.size;
                                    });
                                  }
                                }
                              },
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: const Color(0xFF2A2A2A)),
                                  color: const Color(0xFF232323),
                                ),
                                child: const Icon(
                                  Icons.attach_file,
                                  size: 18,
                                  color: Color(0xFF20B8CD),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Web search tool button: icon only, opens dropdown like web Ferramenta
                            GestureDetector(
                              key: _toolButtonKey,
                              onTap: () {
                                _showToolMenu();
                              },
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFF2A2A2A),
                                  ),
                                  color: const Color(0xFF232323),
                                ),
                                child: const Icon(
                                  Icons.auto_fix_high,
                                  size: 18,
                                  color: Color(0xFF20B8CD),
                                ),
                              ),
                            ),
                            if (_webSearchSelected) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF232323),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'Peskiza Web',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF20B8CD),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    GestureDetector(
                                      onTap: () {
                                        setState(() {
                                          _webSearchSelected = false;
                                        });
                                      },
                                      child: const Icon(
                                        Icons.close,
                                        size: 14,
                                        color: Color(0xFF9CA3AF),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: 'Kansela',
                        preferBelow: false,
                        child: GestureDetector(
                          onTap: _sending ? _cancelGeneration : () async {
                            await _sendWithFile();
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(0xFF20B8CD),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _sending ? Icons.stop_rounded : Icons.send,
                              size: 20,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_fileError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6.0),
                      child: Text(
                        _fileError!,
                        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Labadain bele fó resposta ne\'ebé ladún loos. Konfirma filafali informasaun importante sira.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: Color(0xFF9CA3AF),
                  ),
                ),
                const SizedBox(height: 2),
                RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF9CA3AF),
                    ),
                    children: [
                      TextSpan(text: '© ${DateTime.now().year} LIX | '),
                      TextSpan(
                        text: 'Polítika Privasidade',
                        style: const TextStyle(
                          decoration: TextDecoration.underline,
                        ),
                        recognizer: TapGestureRecognizer()
                          ..onTap = () async {
                            await launchUrlString(
                              'https://www.labadain.com/privasidade',
                              mode: LaunchMode.externalApplication,
                            );
                          },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusIndicator() {
    String text;
    switch (_statusPhase) {
      case 'analiza':
        text = 'Analiza…';
        break;
      case 'finaliza':
        text = 'Finaliza...';
        break;
      case 'prosesa':
      default:
        text = 'Prosesa...';
        break;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            color: Color(0xFF9CA3AF),
          ),
        ),
      ],
    );
  }

  Widget _buildMessageActions(int index, String content) {
    final liked = _likedMessages.contains(index);
    final disliked = _dislikedMessages.contains(index);
    final copied = _copiedMessages.contains(index);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Copy button
        IconButton(
          iconSize: 18,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(),
          icon: Icon(
            Icons.content_copy,
            color: copied ? const Color(0xFF20B8CD) : const Color(0xFF9CA3AF),
          ),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: content));
            if (!mounted) return;
            setState(() {
              _copiedMessages.add(index);
            });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Kópia ba clipboard')),
            );
          },
        ),
        // Like button
        IconButton(
          iconSize: 18,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(),
          icon: Icon(
            Icons.thumb_up_alt_outlined,
            color: liked ? const Color(0xFF20B8CD) : const Color(0xFF9CA3AF),
          ),
          onPressed: () {
            setState(() {
              if (liked) {
                _likedMessages.remove(index);
              } else {
                _likedMessages.add(index);
                _dislikedMessages.remove(index);
              }
            });
          },
        ),
        // Dislike button
        IconButton(
          iconSize: 18,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(),
          icon: Icon(
            Icons.thumb_down_alt_outlined,
            color: disliked ? Colors.redAccent : const Color(0xFF9CA3AF),
          ),
          onPressed: () {
            setState(() {
              if (disliked) {
                _dislikedMessages.remove(index);
              } else {
                _dislikedMessages.add(index);
                _likedMessages.remove(index);
              }
            });
          },
        ),
      ],
    );
  }
}

class _WelcomeView extends StatelessWidget {
  const _WelcomeView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: const [
            SizedBox(height: 8),
            _WelcomeAvatar(),
            SizedBox(height: 16),
            Text(
              'Ita sei konversa ho Labadain',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Ita-nia asistente AI ba Tetun',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuthSheet extends StatefulWidget {
  final ApiClient api;
  final Future<void> Function(UserModel user) onLoginSuccess;

  const _AuthSheet({
    required this.api,
    required this.onLoginSuccess,
  });

  @override
  State<_AuthSheet> createState() => _AuthSheetState();
}

class _AuthSheetState extends State<_AuthSheet> {
  String _authMode = 'login'; // or 'signup'
  bool _authLoading = false;
  String? _authError;
  String? _lastAuthEmail;
  bool _canResendConfirmation = false;

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: <String>['email', 'profile'],
  );

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleAuthSubmit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final name = _nameController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _authError = 'Favór kompleta ita-nia email no password.';
      });
      return;
    }

    setState(() {
      _authError = null;
      _authLoading = true;
      _lastAuthEmail = email;
    });

    final signup = _authMode == 'signup';
    try {
      final result = await widget.api.authenticate(
        signup: signup,
        email: email,
        name: name,
        password: password,
      );

      if (signup) {
        // Mirror web behavior: require email confirmation before login.
        setState(() {
          _authMode = 'login';
          _authError =
              'Ita-nia konta kria tiha ona ho susesu. Favór hare ita-nia email atu konfirma hodi bele halo login.';
          _canResendConfirmation = true;
        });
      } else {
        // Tag provider as email for login, mirroring web behavior.
        final taggedResult = Map<String, dynamic>.from(result);
        taggedResult['provider'] = 'email';
        final user = UserModel.fromJson(taggedResult);
        await widget.onLoginSuccess(user);
        if (!mounted) return;
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      final body = e.body;
      final detail = (body != null ? body['detail'] : null) as String?;
      if (e.statusCode == 403 && detail != null &&
          detail.contains('konfirma ita-nia email')) {
        setState(() {
          _authError = detail;
          _canResendConfirmation = true;
        });
      } else {
        setState(() {
          _authError = detail ?? e.message;
        });
      }
    } catch (e) {
      setState(() {
        _authError = 'Erru iha login. Favór koko filafali iha minutu balu nia laran.';
      });
    } finally {
      if (!mounted) return;
      setState(() {
        _authLoading = false;
      });
    }
  }

  Future<void> _handleResendConfirmation() async {
    final email = _lastAuthEmail;
    if (email == null || email.isEmpty) {
      setState(() {
        _authError = 'Favór login ka signup lai karik seidauk iha asesu.';
      });
      return;
    }

    setState(() {
      _authLoading = true;
      _authError = null;
    });

    try {
      final body = await widget.api.resendConfirmation(email);
      final msg = (body['message'] as String?) ??
          'Link konfirmasaun foun haruka tiha ona ba ita-nia email. Favór hare ita-nia inbox (nomós iha spam/junk folder).';
      setState(() {
        _authError = msg;
        _canResendConfirmation = true;
      });
    } on ApiException catch (e) {
      setState(() {
        _authError = e.message;
      });
    } catch (e) {
      setState(() {
        _authError = 'Labadain la konsege haruka email konfirmasaun. Favór koko filafali iha minutu balu nia laran.';
      });
    } finally {
      if (!mounted) return;
      setState(() {
        _authLoading = false;
      });
    }
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() {
      _authLoading = true;
      _authError = null;
    });

    try {
      final account = await _googleSignIn.signIn();
      if (account == null) {
        setState(() {
          _authError = 'Login Google kansela.';
        });
        return;
      }

      final email = account.email;
      final displayName = account.displayName;
      final name = (displayName != null && displayName.isNotEmpty)
          ? displayName
          : email.split('@').first;
      final image = account.photoUrl;
      final providerId = account.id;

      final result = await widget.api.authenticateWithGoogle(
        email: email,
        name: name,
        image: image,
        providerId: providerId,
      );
      // Tag provider as google so we can adjust UI behavior.
      final taggedResult = Map<String, dynamic>.from(result);
      taggedResult['provider'] = 'google';
      final user = UserModel.fromJson(taggedResult);
      await widget.onLoginSuccess(user);
      if (!mounted) return;
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      final body = e.body;
      final detail = (body != null ? body['detail'] : null) as String?;
      setState(() {
        _authError = detail ?? e.message;
      });
    } on PlatformException catch (_) {
      setState(() {
        _authError = 'Login ho Google la susesu. Favór koko filafali ka uza login ho email.';
      });
    } catch (_) {
      setState(() {
        _authError = 'Erru iha login ho Google. Favór koko filafali iha minutu balu nia laran.';
      });
    } finally {
      if (!mounted) return;
      setState(() {
        _authLoading = false;
      });
    }
  }

  Future<void> _handleAppleSignIn() async {
    // Apple native sign-in is only supported on iOS; on Android we show
    // a friendly message instead of calling the platform-specific API.
    if (!Platform.isIOS) {
      setState(() {
        _authError = 'Sign in with Apple disponivel deit iha iOS (iPhone no iPad).';
      });
      return;
    }

    setState(() {
      _authLoading = true;
      _authError = null;
    });

    try {
      final credential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
      );
      // Start from values Apple returns directly.
      String? email = credential.email;
      final fullName = credential.givenName != null || credential.familyName != null
          ? '${credential.givenName ?? ''} ${credential.familyName ?? ''}'.trim()
          : null;

      String? providerId;

      // Mirror web: decode the identity token (JWT) to extract
      // email and a stable provider_id (sub) when available.
      final rawIdentityToken = credential.identityToken;
      if (rawIdentityToken != null && rawIdentityToken.isNotEmpty) {
        try {
          final parts = rawIdentityToken.split('.');
          if (parts.length == 3) {
            final payloadBase64 = base64.normalize(
              parts[1].replaceAll('-', '+').replaceAll('_', '/'),
            );
            final payloadJson = utf8.decode(base64.decode(payloadBase64));
            final payload = jsonDecode(payloadJson) as Map<String, dynamic>;

            email ??= payload['email'] as String?;
            providerId = payload['sub'] as String?;
          }
        } catch (_) {
          // If decoding fails, fall back to the direct fields only.
        }
      }

      providerId ??= credential.userIdentifier;

      // Derive display name, similar to web: prefer real name,
      // otherwise fall back to email local-part.
      String? name = fullName;
      if ((name == null || name.isEmpty) && email != null && email.contains('@')) {
        name = email.split('@').first;
      }

      if (email == null || email.isEmpty || name == null || name.isEmpty) {
        setState(() {
          _authError = 'Autentikasaun ho Apple la hetan email ne\'ebe validu.';
        });
        return;
      }

      final result = await widget.api.authenticateWithApple(
        email: email,
        name: name,
        providerId: providerId,
      );
      // Tag provider as apple so we can adjust UI behavior.
      final taggedResult = Map<String, dynamic>.from(result);
      taggedResult['provider'] = 'apple';
      final user = UserModel.fromJson(taggedResult);
      await widget.onLoginSuccess(user);
      if (!mounted) return;
      Navigator.of(context).pop();
    } on SignInWithAppleAuthorizationException catch (e) {
      // Log detailed Apple sign-in error for debugging on device / Xcode.
      // This helps understand configuration issues (capabilities, bundle ID, etc.).
      // Example: code=failed, notHandled, invalidResponse, unknown.
      // The plain "Autentikasaun ho Apple la susesu" message is kept for users.
      // You can inspect the console while testing on iOS.
      // ignore: avoid_print
      print('Apple sign-in error: code=${e.code}, message=${e.message}');
      if (e.code == AuthorizationErrorCode.canceled) {
        setState(() {
          _authError = 'Login Apple kansela.';
        });
      } else {
        setState(() {
          _authError = 'Autentikasaun ho Apple la susesu.';
        });
      }
    } on ApiException catch (e) {
      final detail = e.body != null ? e.body!['detail'] as String? : null;
      setState(() {
        _authError = detail ?? e.message;
      });
    } catch (_) {
      setState(() {
        _authError = 'Erru iha login ho Apple. Favór koko filafali iha minutu balu nia laran.';
      });
    } finally {
      if (!mounted) return;
      setState(() {
        _authLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthContent(
      authMode: _authMode,
      loading: _authLoading,
      error: _authError,
      canResendConfirmation: _canResendConfirmation,
      onToggleMode: () {
        setState(() {
          _authMode = _authMode == 'login' ? 'signup' : 'login';
          _authError = null;
          _canResendConfirmation = false;
        });
      },
      onSubmit: _handleAuthSubmit,
      onResendConfirmation: _handleResendConfirmation,
      onGoogleSignIn: _handleGoogleSignIn,
      onAppleSignIn: _handleAppleSignIn,
      nameController: _nameController,
      emailController: _emailController,
      passwordController: _passwordController,
    );
  }
}

class _AuthContent extends StatelessWidget {
  final String authMode;
  final bool loading;
  final String? error;
  final bool canResendConfirmation;
  final VoidCallback onToggleMode;
  final Future<void> Function() onSubmit;
  final VoidCallback onResendConfirmation;
  final VoidCallback onGoogleSignIn;
  final VoidCallback onAppleSignIn;
  final TextEditingController nameController;
  final TextEditingController emailController;
  final TextEditingController passwordController;

  const _AuthContent({
    required this.authMode,
    required this.loading,
    required this.error,
    required this.canResendConfirmation,
    required this.onToggleMode,
    required this.onSubmit,
    required this.onResendConfirmation,
    required this.onGoogleSignIn,
    required this.onAppleSignIn,
    required this.nameController,
    required this.emailController,
    required this.passwordController,
  });

  @override
  Widget build(BuildContext context) {
    final isSignup = authMode == 'signup';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2A2A),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Center(
              child: Text(
                isSignup ? 'Kria konta iha LIX-R361' : 'Labadain LIX-R361',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 2),
            Center(
              child: Text(
                isSignup ? 'Kria konta foun ida ba asesu' : 'Login hodi bele asesu',
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF9CA3AF),
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),
            if (isSignup) ...[
              TextField(
                controller: nameController,
                enabled: !loading,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                cursorColor: const Color(0xFF20B8CD),
                decoration: InputDecoration(
                  hintText: 'Naran Kompletu',
                  hintStyle: const TextStyle(color: Color(0xFF6B7280)),
                  filled: true,
                  fillColor: const Color(0xFF0D0D0D),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: Color(0xFF2A2A2A)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: Color(0xFF20B8CD)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: emailController,
              enabled: !loading,
              keyboardType: TextInputType.emailAddress,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              cursorColor: const Color(0xFF20B8CD),
              decoration: InputDecoration(
                hintText: 'Email',
                hintStyle: const TextStyle(color: Color(0xFF6B7280)),
                filled: true,
                fillColor: const Color(0xFF0D0D0D),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFF2A2A2A)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFF20B8CD)),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: passwordController,
              enabled: !loading,
              obscureText: true,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              cursorColor: const Color(0xFF20B8CD),
              decoration: InputDecoration(
                hintText: 'Password',
                hintStyle: const TextStyle(color: Color(0xFF6B7280)),
                filled: true,
                fillColor: const Color(0xFF0D0D0D),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFF2A2A2A)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: Color(0xFF20B8CD)),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF20B8CD),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: loading
                    ? null
                    : () {
                        onSubmit();
                      },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (loading) ...[
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      isSignup
                          ? (loading ? 'Kria hela konta...' : 'Kria Konta')
                          : (loading ? 'Login...' : 'Login'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: const [
                Expanded(
                  child: Divider(
                    color: Color(0xFF2A2A2A),
                    thickness: 1,
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  'or',
                  style: TextStyle(
                    fontSize: 11,
                    color: Color(0xFF9CA3AF),
                    letterSpacing: 0.5,
                  ),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Divider(
                    color: Color(0xFF2A2A2A),
                    thickness: 1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF2A2A2A)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  backgroundColor: const Color(0xFF0D0D0D),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: loading ? null : onGoogleSignIn,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.login,
                      size: 18,
                      color: Color(0xFF20B8CD),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isSignup ? 'Sign up with Google' : 'Sign in with Google',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
            if (Platform.isIOS) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF2A2A2A)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  onPressed: loading ? null : onAppleSignIn,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const [
                      Text(
                        '\uf8ff',
                        style: TextStyle(
                          fontSize: 18,
                          color: Colors.black,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Sign in with Apple',
                        style: TextStyle(color: Colors.black),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (error != null && error!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0x337F1D1D),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0x80991B1B),
                  ),
                ),
                child: Text(
                  error!,
                  style: const TextStyle(
                    color: Color(0xFFF87171),
                    fontSize: 13,
                  ),
                ),
              ),
            ],
            if (canResendConfirmation) ...[
              const SizedBox(height: 10),
              Center(
                child: TextButton(
                  onPressed: loading ? null : onResendConfirmation,
                  child: const Text(
                    'Seidauk simu email konfirmasaun? Haruka fali link foun ida.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF20B8CD)),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Center(
              child: RichText(
                textAlign: TextAlign.center,
                text: TextSpan(
                  text: isSignup
                      ? 'Konta iha tiha ona? '
                      : 'Seidauk iha konta? ',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF9CA3AF),
                  ),
                  children: [
                    TextSpan(
                      text: isSignup ? 'Login' : 'Kria Konta',
                      style: const TextStyle(
                        color: Color(0xFF20B8CD),
                      ),
                      recognizer: TapGestureRecognizer()
                        ..onTap = loading ? null : onToggleMode,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExternalLinkChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _ExternalLinkChip({
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: Colors.transparent,
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _ExternalLinkRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ExternalLinkRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: const Color(0xFF0D0D0D),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 22,
              color: const Color(0xFF20B8CD),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WelcomeAvatar extends StatelessWidget {
  const _WelcomeAvatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [Color(0xFF20B8CD), Color(0xFF1BA5BA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/ai-avatar.png',
        fit: BoxFit.cover,
      ),
    );
  }
}

class _UserAvatar extends StatelessWidget {
  const _UserAvatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFF2563EB),
      ),
      alignment: Alignment.center,
      child: const Text(
        'U',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _AssistantAvatar extends StatelessWidget {
  const _AssistantAvatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [Color(0xFF20B8CD), Color(0xFF1BA5BA)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: const Text(
        'L',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }
}
