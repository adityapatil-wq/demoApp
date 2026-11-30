import 'dart:convert';

import 'package:http/http.dart' as http;

class Todo {
  const Todo({required this.id, required this.title, this.done = false});

  factory Todo.fromJson(Map<String, dynamic> json) => Todo(
        id: json['id'] as String,
        title: json['title'] as String,
        done: json['done'] as bool,
      );

  final String id;
  final String title;
  final bool done;
}

class ApiException implements Exception {
  ApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Backend operations the UI depends on. Swapped for a fake in tests.
abstract class TodoApi {
  Future<List<Todo>> list();
  Future<Todo> create(String title);
  Future<Todo> update(String id, {String? title, bool? done});
  Future<void> delete(String id);
}

class HttpTodoApi implements TodoApi {
  HttpTodoApi({String? baseUrl, http.Client? client})
      : _baseUrl = baseUrl ??
            const String.fromEnvironment(
              'API_URL',
              defaultValue: 'http://localhost:3000',
            ),
        _client = client ?? http.Client();

  final String _baseUrl;
  final http.Client _client;

  static const _jsonHeaders = {'Content-Type': 'application/json'};

  Uri _uri(String path) => Uri.parse('$_baseUrl$path');

  Future<http.Response> _send(Future<http.Response> request) async {
    final http.Response response;
    try {
      response = await request.timeout(const Duration(seconds: 10));
    } catch (_) {
      throw ApiException('Cannot reach the server at $_baseUrl');
    }
    if (response.statusCode >= 400) {
      var message = 'Request failed (${response.statusCode})';
      try {
        message = (jsonDecode(response.body) as Map)['error'] as String;
      } catch (_) {}
      throw ApiException(message);
    }
    return response;
  }

  @override
  Future<List<Todo>> list() async {
    final response = await _send(_client.get(_uri('/todos')));
    final data = jsonDecode(response.body) as List<dynamic>;
    return data
        .map((item) => Todo.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Todo> create(String title) async {
    final response = await _send(_client.post(
      _uri('/todos'),
      headers: _jsonHeaders,
      body: jsonEncode({'title': title}),
    ));
    return Todo.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  @override
  Future<Todo> update(String id, {String? title, bool? done}) async {
    final response = await _send(_client.put(
      _uri('/todos/$id'),
      headers: _jsonHeaders,
      body: jsonEncode({
        'title': ?title,
        'done': ?done,
      }),
    ));
    return Todo.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  @override
  Future<void> delete(String id) async {
    await _send(_client.delete(_uri('/todos/$id')));
  }
}
