import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final int statusCode;
  final String message;
  final Map<String, dynamic>? body;

  ApiException(this.statusCode, this.message, [this.body]);

  @override
  String toString() => 'ApiException($statusCode, $message)';
}

class ApiClient {
  /// Save chat history for a user to the backend.
  Future<Map<String, dynamic>> saveChatHistory({
    required int userId,
    int? chatId,
    required List<Map<String, dynamic>> messages,
  }) async {
    final uri = Uri.parse('$baseUrl/chats/save');
    final body = {
      'user_id': userId,
      if (chatId != null) 'chat_id': chatId,
      'messages': messages,
    };
    final response = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to save chat history: ${response.statusCode}');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Delete a chat for a user from the backend.
  Future<void> deleteChat({
    required int userId,
    required int chatId,
  }) async {
    final uri = Uri.parse('$baseUrl/chats/$chatId?user_id=$userId');
    final response = await http.delete(uri);
    if (response.statusCode != 200) {
      throw Exception('Failed to delete chat: ${response.statusCode}');
    }
  }

  /// Load chat history for a user from the backend.
  Future<List<Map<String, dynamic>>> fetchChatHistory(int userId) async {
    final uri = Uri.parse('$baseUrl/chats?user_id=$userId');
    final response = await http.get(uri);
    if (response.statusCode != 200) {
      throw Exception('Failed to load chat history: ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final chats = decoded['chats'] as List<dynamic>?;
    if (chats == null) return [];
    return List<Map<String, dynamic>>.from(chats);
  }
  // Base URL for the backend.
  // Mirrors the web's NEXT_PUBLIC_API_BASE: override at build time with
  //   --dart-define=LABADAIN_API_BASE=https://api.labadain.com
  // and default to local development when not provided.
  static const String baseUrl = String.fromEnvironment(
    'LABADAIN_API_BASE',
    defaultValue: 'https://api.labadain.com',
  );

  http.Client? _currentStreamClient;

  /// Non-streaming call (kept for potential future use).
  Future<String> sendMessage(String text, {bool forceSearch = false}) async {
    final uri = Uri.parse('$baseUrl/chat');

    final body = {
      'messages': [
        {
          'role': 'user',
          'content': text,
        }
      ],
      if (forceSearch) 'force_search': true,
    };

    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );

    if (response.statusCode != 200) {
      throw Exception('Failed to get response: ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final message = decoded['message'] as Map<String, dynamic>?;
    final content = message != null ? message['content'] as String? : null;
    return content ?? '';
  }

  /// Streaming SSE call to /chat/stream.
  ///
  /// The `messages` list should mirror the web frontend: full history of
  /// user/assistant messages (role + content), including the latest user
  /// message that triggered this request.
  Stream<String> streamMessage(List<Map<String, dynamic>> messages, {bool forceSearch = false}) async* {
    final uri = Uri.parse('$baseUrl/chat/stream');
    final body = <String, dynamic>{
      'messages': messages,
      if (forceSearch) 'force_search': true,
    };

    // Cancel any previous stream client before starting a new one.
    _currentStreamClient?.close();
    final client = http.Client();
    _currentStreamClient = client;
    try {
      final request = http.Request('POST', uri)
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);

      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw Exception('Failed to stream response: ${response.statusCode}');
      }

      // Parse Server-Sent Events correctly, preserving newlines within events.
      var buffer = '';
      final eventBuffer = StringBuffer();

      await for (final chunk in response.stream.transform(utf8.decoder)) {
        buffer += chunk;
        int index;

        while ((index = buffer.indexOf('\n')) != -1) {
          var line = buffer.substring(0, index);
          buffer = buffer.substring(index + 1);

          // Normalize line endings: strip a trailing '\r' from CRLF sequences
          // so it doesn't end up inside message content (which can break URLs).
          if (line.endsWith('\r')) {
            line = line.substring(0, line.length - 1);
          }

          // Blank line means end of the current SSE event.
          if (line.trim().isEmpty) {
            if (eventBuffer.isNotEmpty) {
              final data = eventBuffer.toString();
              eventBuffer.clear();

              if (data.trim() == '[DONE]') {
                return;
              }

              // Yield the full event payload (may contain newlines).
              yield data;
            }
            continue;
          }

          if (line.startsWith('data:')) {
            // Match web behavior: skip the optional space after 'data:'
            // so we don't introduce extra leading spaces into content.
            final dataLine = line.length > 6 && line[5] == ' '
                ? line.substring(6)
                : line.substring(5);

            // Handle [DONE] when sent as a single data line.
            if (dataLine.trim() == '[DONE]') {
              return;
            }

            if (eventBuffer.isNotEmpty) {
              eventBuffer.write('\n');
            }
            eventBuffer.write(dataLine);
          }
        }
      }

      // Flush any remaining buffered event when the stream closes.
      if (eventBuffer.isNotEmpty) {
        final data = eventBuffer.toString();
        if (data.trim() != '[DONE]') {
          yield data;
        }
      }
    } finally {
      client.close();
      if (identical(_currentStreamClient, client)) {
        _currentStreamClient = null;
      }
    }
  }

  /// Cancel the current streaming request, if any.
  void cancelCurrentStream() {
    _currentStreamClient?.close();
    _currentStreamClient = null;
  }

  /// Email/password authentication (login or signup).
  Future<Map<String, dynamic>> authenticate({
    required bool signup,
    required String email,
    String? name,
    required String password,
  }) async {
    final endpoint = signup ? 'signup' : 'login';
    final uri = Uri.parse('$baseUrl/auth/$endpoint');

    final payload = <String, dynamic>{
      'email': email,
      'password': password,
      if (signup) 'name': (name == null || name.trim().isEmpty)
          ? email.split('@').first
          : name.trim(),
    };

    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );

    Map<String, dynamic>? body;
    try {
      if (response.body.isNotEmpty) {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore JSON errors; we'll fall back to status-based message.
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = (body != null ? body['detail'] : null) as String?;
      throw ApiException(
        response.statusCode,
        detail ?? 'Authentication failed (status ${response.statusCode})',
        body,
      );
    }

    return body ?? <String, dynamic>{};
  }

  /// Resend email confirmation link.
  Future<Map<String, dynamic>> resendConfirmation(String email) async {
    final uri = Uri.parse('$baseUrl/auth/resend-confirmation');
    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'email': email}),
    );

    Map<String, dynamic>? body;
    try {
      if (response.body.isNotEmpty) {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore JSON errors.
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = (body != null ? body['detail'] : null) as String?;
      throw ApiException(
        response.statusCode,
        detail ?? 'La konsege haruka fali email konfirmasaun nian.',
        body,
      );
    }

    return body ?? <String, dynamic>{};
  }

  /// Update user profile (e.g., change display name).
  Future<Map<String, dynamic>> updateProfile({
    required int userId,
    required String token,
    required String name,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/profile/update');
    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'user_id': userId,
        'token': token,
        'name': name,
      }),
    );

    Map<String, dynamic>? body;
    try {
      if (response.body.isNotEmpty) {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore JSON errors; we'll fall back to status-based message.
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = (body != null ? body['detail'] : null) as String?;
      throw ApiException(
        response.statusCode,
        detail ?? 'La konsege atualiza profil.',
        body,
      );
    }

    return body ?? <String, dynamic>{};
  }

  /// Delete user account (mirrors web /auth/delete-account).
  Future<void> deleteAccount({
    required int userId,
    required String token,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/delete-account');
    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'user_id': userId,
        'token': token,
      }),
    );

    Map<String, dynamic>? body;
    try {
      if (response.body.isNotEmpty) {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore JSON errors.
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = (body != null ? body['detail'] : null) as String?;
      throw ApiException(
        response.statusCode,
        detail ?? 'La konsege apaga konta.',
        body,
      );
    }
  }

  /// Google authentication (mirrors web /auth/google payload).
  Future<Map<String, dynamic>> authenticateWithGoogle({
    required String email,
    required String name,
    String? image,
    String? providerId,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/google');

    final payload = <String, dynamic>{
      'email': email,
      'name': name,
      if (image != null) 'image': image,
      if (providerId != null) 'provider_id': providerId,
    };

    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );

    Map<String, dynamic>? body;
    try {
      if (response.body.isNotEmpty) {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore JSON errors; we'll fall back to status-based message.
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = (body != null ? body['detail'] : null) as String?;
      throw ApiException(
        response.statusCode,
        detail ?? 'Google authentication failed (status ${response.statusCode})',
        body,
      );
    }

    return body ?? <String, dynamic>{};
  }

  /// Apple authentication (mirrors web /auth/apple payload).
  Future<Map<String, dynamic>> authenticateWithApple({
    required String email,
    required String name,
    String? providerId,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/apple');

    final payload = <String, dynamic>{
      'email': email,
      'name': name,
      'image': null,
      if (providerId != null) 'provider_id': providerId,
    };

    final response = await http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );

    Map<String, dynamic>? body;
    try {
      if (response.body.isNotEmpty) {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore JSON errors; we'll fall back to status-based message.
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = (body != null ? body['detail'] : null) as String?;
      // Include status code in the fallback message so it's easier to
      // diagnose issues like gateway errors or misconfigured routes.
      final fallbackMessage =
          detail ?? 'Autentikasaun ho Apple la susesu (status ${response.statusCode}).';
      throw ApiException(
        response.statusCode,
        fallbackMessage,
        body,
      );
    }

    return body ?? <String, dynamic>{};
  }
}
