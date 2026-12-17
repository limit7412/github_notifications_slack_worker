/// GitHub の REST API の読み取り。
library;

import 'dart:convert';

import '../http.dart';

/// GitHub の API から期待した応答を得られなかったことを表す例外。
class GithubApiException implements Exception {
  const GithubApiException(this.message);

  final String message;

  @override
  String toString() => 'GithubApiException: $message';
}

/// GitHub の API に送るリクエストのヘッダ。
Map<String, String> githubHeaders(String token) => {
  'Authorization': 'Bearer $token',
  'Accept': 'application/vnd.github+json',
  'X-GitHub-Api-Version': '2022-11-28',
  // GitHub は User-Agent の無いリクエストを 403 で拒否する。
  // Workers の fetch は User-Agent を自動では付けない。
  'User-Agent': 'github-notifications-slack-worker',
};

/// 検索で見つかった PR。通知に使う項目だけを持つ。
class Pull {
  const Pull({
    required this.repo,
    required this.url,
    required this.title,
    this.authorLogin,
    this.authorUrl,
    this.labels = const [],
  });

  /// 検索結果の 1 件から作る。
  factory Pull.fromJson(Map<String, Object?> json) {
    final user = json['user'];
    final labels = json['labels'];
    return Pull(
      repo: _repoFullName(json['repository_url']),
      url: _string(json['html_url']),
      title: _string(json['title']),
      authorLogin: user is Map<String, Object?>
          ? user['login'] as String?
          : null,
      authorUrl: user is Map<String, Object?>
          ? user['html_url'] as String?
          : null,
      labels: [
        if (labels is List<Object?>)
          for (final label in labels)
            if (label is Map<String, Object?>) _string(label['name']),
      ],
    );
  }

  /// リポジトリの `owner/name`。
  final String repo;

  /// PR のページの URL。
  final String url;

  /// PR のタイトル。
  final String title;

  /// 作成者の login。作成者が分からなければ null。
  final String? authorLogin;

  /// 作成者のページの URL。
  final String? authorUrl;

  /// PR に付いているラベルの名前。
  final List<String> labels;

  /// リポジトリの owner の login。
  String get owner => repo.split('/').first;

  /// [names] のいずれかのラベルが付いているかを返す。
  ///
  /// [names] には小文字に揃えた名前を渡す。
  bool hasAnyLabel(Set<String> names) =>
      labels.any((label) => names.contains(label.trim().toLowerCase()));

  static String _string(Object? value) => value is String ? value : '';

  /// `https://api.github.com/repos/owner/name` から `owner/name` を取り出す。
  ///
  /// 検索結果にはリポジトリの名前そのものの項目が無く、この URL しか無い。
  static String _repoFullName(Object? repositoryUrl) {
    const marker = '/repos/';
    final url = _string(repositoryUrl);
    final index = url.indexOf(marker);
    return index < 0 ? '' : url.substring(index + marker.length);
  }
}

/// GitHub の API を読むクライアント。送るのは GET だけである。
class GithubClient {
  GithubClient({required this._token, required this._get});

  /// 検索の 1 ページあたりの件数。API の上限である。
  static const perPage = 100;

  /// 検索で読むページ数の上限。
  ///
  /// Search API は 1 つの検索につき 1,000 件までしか返さない。
  static const maxPages = 10;

  final String _token;
  final HttpGet _get;

  /// トークンの持ち主の login を返す。
  Future<String> authenticatedLogin() async {
    final json = await _getJson('/user', const {}, 'authenticated user');
    final login = json is Map<String, Object?> ? json['login'] : null;
    if (login is! String || login.isEmpty) {
      throw const GithubApiException('authenticated user has no login');
    }
    return login;
  }

  /// [query] に一致する open な PR を、新しく作られた順にすべて返す。
  ///
  /// [query] は検索の修飾子で、`is:pr is:open` は自動で付ける。
  ///
  /// 検索結果が打ち切られていた場合は [onWarning] に内容を渡す。
  /// 検索のインデックスが応答の時点で不完全だと GitHub が伝えてきた場合と、
  /// [maxPages] ページを読んでも続きがあった場合である。
  Future<List<Pull>> searchOpenPulls(
    String query, {
    void Function(String message)? onWarning,
  }) async {
    final pulls = <Pull>[];
    for (var page = 1; page <= maxPages; page++) {
      final json = await _getJson('/search/issues', {
        'q': 'is:pr is:open $query',
        'sort': 'created',
        'order': 'desc',
        'per_page': '$perPage',
        'page': '$page',
      }, 'search($query)');
      final items = json is Map<String, Object?> ? json['items'] : null;
      if (json is! Map<String, Object?> || items is! List<Object?>) {
        throw GithubApiException('search($query) returned an unexpected body');
      }
      if (json['incomplete_results'] == true) {
        onWarning?.call('search($query) returned incomplete results');
      }
      pulls.addAll([
        for (final item in items)
          if (item is Map<String, Object?>) Pull.fromJson(item),
      ]);
      if (items.length < perPage) return pulls;
    }
    onWarning?.call('search($query) has more than ${maxPages * perPage} pulls');
    return pulls;
  }

  Future<Object?> _getJson(
    String path,
    Map<String, String> query,
    String label,
  ) async {
    final res = await _get(
      Uri.https('api.github.com', path, query.isEmpty ? null : query),
      headers: githubHeaders(_token),
    );
    if (res.status != 200) {
      // 応答の本文は載せない。検索条件やリポジトリの名前が入りうるためである。
      throw GithubApiException('$label returned HTTP ${res.status}');
    }
    try {
      return jsonDecode(res.body);
    } on FormatException {
      throw GithubApiException('$label returned a non-JSON body');
    }
  }
}
