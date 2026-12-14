/// Secret から読む設定。
library;

/// 設定に誤りがあることを表す例外。
class ConfigException implements Exception {
  const ConfigException(this.message);

  final String message;

  @override
  String toString() => 'ConfigException: $message';
}

/// Worker の設定。
class Config {
  const Config({
    required this.githubToken,
    required this.slackBotToken,
    required this.slackChannelId,
    required this.slackAlertChannelId,
    this.excludeLabels = const {},
    this.includeOwners = const {},
    this.excludeOwners = const {},
  });

  /// [secrets] から設定を読む。
  ///
  /// [secrets] は Secret の名前から値への対応で、未登録の名前は含めない。
  /// 必須の Secret が欠けていれば、欠けている名前をすべて挙げて
  /// [ConfigException] を投げる。
  factory Config.fromSecrets(Map<String, String> secrets) {
    final missing = [
      for (final name in requiredSecretNames)
        if ((secrets[name] ?? '').trim().isEmpty) name,
    ];
    if (missing.isNotEmpty) {
      throw ConfigException('missing secrets: ${missing.join(', ')}');
    }
    return Config(
      githubToken: secrets['GITHUB_TOKEN']!.trim(),
      slackBotToken: secrets['SLACK_BOT_TOKEN']!.trim(),
      slackChannelId: secrets['SLACK_CHANNEL_ID']!.trim(),
      slackAlertChannelId: secrets['SLACK_ALERT_CHANNEL_ID']!.trim(),
      excludeLabels: parseNames(secrets['EXCLUDE_LABELS']),
      includeOwners: parseNames(secrets['INCLUDE_OWNERS']),
      excludeOwners: parseNames(secrets['EXCLUDE_OWNERS']),
    );
  }

  /// 登録が必須の Secret の名前。`wrangler.jsonc` の `secrets.required` と揃える。
  static const requiredSecretNames = [
    'GITHUB_TOKEN',
    'SLACK_BOT_TOKEN',
    'SLACK_CHANNEL_ID',
    'SLACK_ALERT_CHANNEL_ID',
  ];

  /// 登録を省略できる Secret の名前。
  static const optionalSecretNames = [
    'EXCLUDE_LABELS',
    'INCLUDE_OWNERS',
    'EXCLUDE_OWNERS',
  ];

  /// GitHub の API を呼ぶトークン。
  final String githubToken;

  /// Slack アプリの Bot User OAuth Token。
  final String slackBotToken;

  /// 通知を流すチャンネルの ID。
  final String slackChannelId;

  /// アラートを流すチャンネルの ID。
  final String slackAlertChannelId;

  /// 通知から外す PR のラベル名。小文字に揃えてある。
  final Set<String> excludeLabels;

  /// 通知する owner。小文字に揃えてある。空なら owner で絞らない。
  final Set<String> includeOwners;

  /// 通知しない owner。小文字に揃えてある。
  final Set<String> excludeOwners;

  /// [owner] のリポジトリを通知の対象にするかを返す。
  ///
  /// [includeOwners] で絞った結果から [excludeOwners] を引く。
  /// 同じ名前が両方にあれば、除外が優先される。
  bool allowsOwner(String owner) {
    final name = owner.trim().toLowerCase();
    if (excludeOwners.contains(name)) return false;
    return includeOwners.isEmpty || includeOwners.contains(name);
  }

  /// カンマ区切りの名前を集合にする。
  ///
  /// GitHub はラベル名も owner の login も大文字小文字を区別しないので、
  /// 比較のために小文字に揃える。前後の空白と空の要素は読み捨てる。
  static Set<String> parseNames(String? raw) => {
    for (final name in (raw ?? '').split(','))
      if (name.trim().isNotEmpty) name.trim().toLowerCase(),
  };
}
