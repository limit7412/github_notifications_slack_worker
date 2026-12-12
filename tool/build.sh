#!/bin/sh
# Dart のコードを Workers に載せる JS に変換する。
# wrangler.jsonc の build.command から呼ばれるので、wrangler deploy と
# wrangler dev の前に必ず実行される。手元でも CI でも Workers Builds でも
# 変換の手順はこのファイル 1 つである。
#
# PATH に dart があればそれを使う。無ければ .dart-version のバージョンの
# SDK を取得する。Workers Builds のビルドイメージに Dart は入っていない
# ため、Cloudflare 側のビルドでは毎回取得することになる。
set -eu

cd "$(dirname "$0")/.."

version="$(cat .dart-version)"

if command -v dart >/dev/null 2>&1; then
  dart=dart
else
  # 取得するのは linux x64 用だけである。Workers Builds のビルド環境が
  # Ubuntu の x86_64 なので、それ以外の環境では dart を自分で用意する。
  if [ "$(uname -s)-$(uname -m)" != "Linux-x86_64" ]; then
    echo "build: dart が見つからない。Dart SDK $version を入れて PATH を通すこと" >&2
    exit 1
  fi

  sdk_dir=".dart_tool/sdk/$version"
  dart="$sdk_dir/dart-sdk/bin/dart"
  if [ ! -x "$dart" ]; then
    archive="dartsdk-linux-x64-release.zip"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --retry 3 -o "$tmp/$archive" \
      "https://storage.googleapis.com/dart-archive/channels/stable/release/$version/sdk/$archive"
    # 取得したファイルを、リポジトリに記録したハッシュと照合する。
    # 配布元が差し替えられた場合に、その SDK でビルドしないためである。
    (cd "$tmp" && sha256sum -c "$OLDPWD/tool/dart-sdk.sha256sum")
    mkdir -p "$sdk_dir"
    unzip -q "$tmp/$archive" -d "$sdk_dir"
  fi
fi

# 使う dart が .dart-version と食い違っていたら止める。CI が検証したのと
# 違うコンパイラの出力をデプロイしないためである。
actual="$("$dart" --version 2>&1 | sed -n 's/^Dart SDK version: \([^ ]*\).*/\1/p')"
if [ "$actual" != "$version" ]; then
  echo "build: Dart SDK $actual は .dart-version の $version と一致しない" >&2
  exit 1
fi

"$dart" pub get --enforce-lockfile
"$dart" compile js -O2 --csp -o build/main.dart.js bin/main.dart
