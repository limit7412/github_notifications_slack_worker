import 'dart:convert';

import 'package:github_notifications_slack_worker/http.dart';

/// 偽の HTTP。送られたリクエストを記録し、登録した関数で応答を作る。
class FakeHttp {
  /// GET への応答を作る関数。
  HttpResponse Function(Uri url) onGet = (url) =>
      throw StateError('unexpected GET: $url');

  /// POST への応答を作る関数。本文は JSON として読んで渡す。
  HttpResponse Function(Uri url, Map<String, Object?> body) onPost = (
    url,
    body,
  ) => const HttpResponse(status: 200, body: '{"ok":true}');

  final gets = <Uri>[];
  final getHeaders = <Map<String, String>>[];
  final posts = <Map<String, Object?>>[];

  Future<HttpResponse> get(
    Uri url, {
    required Map<String, String> headers,
  }) async {
    gets.add(url);
    getHeaders.add(headers);
    return onGet(url);
  }

  Future<HttpResponse> post(
    Uri url, {
    required Map<String, String> headers,
    required String body,
  }) async {
    final json = jsonDecode(body) as Map<String, Object?>;
    posts.add(json);
    return onPost(url, json);
  }
}

HttpResponse jsonResponse(Object? body, {int status = 200}) =>
    HttpResponse(status: status, body: jsonEncode(body));

/// 検索結果の 1 件。実在しない名前で作る。
Map<String, Object?> searchItem(
  int number, {
  String repo = 'acme/app',
  String? author = 'alice',
  List<String> labels = const [],
  String? title,
}) => {
  'html_url': 'https://github.com/$repo/pull/$number',
  'title': title ?? 'PR $number',
  'repository_url': 'https://api.github.com/repos/$repo',
  'user': author == null
      ? null
      : {'login': author, 'html_url': 'https://github.com/$author'},
  'labels': [
    for (final name in labels) {'name': name},
  ],
};

Map<String, Object?> searchResult(
  List<Map<String, Object?>> items, {
  bool incomplete = false,
}) => {
  'total_count': items.length,
  'incomplete_results': incomplete,
  'items': items,
};

/// 検索クエリから、区分を決める修飾子の名前（`assignee` など）を取り出す。
String qualifierOf(Uri url) {
  final q = url.queryParameters['q']!;
  return q.split(' ').last.split(':').first;
}
