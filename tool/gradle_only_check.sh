#!/bin/bash
# Assemble a standalone host with no Dart dependency on FlutterLookin.
set -eu
cd "$(dirname "$0")/.."
root="$PWD"
mkdir -p build
host=$(mktemp -d "$root/build/gradle-host.XXXXXX")
echo "$host"
mkdir -p "$host/android/app" "$host/lib"
cp example/android/{build.gradle.kts,settings.gradle.kts,gradle.properties,gradlew,local.properties} "$host/android/"
cp -R example/android/gradle "$host/android/"
cp example/android/app/build.gradle.kts "$host/android/app/"
cp -R example/android/app/src "$host/android/app/"
# flutter pub get regenerates the host's native registrant.
cp example/lib/{native,sample}.dart "$host/lib/"
cat > "$host/pubspec.yaml" <<'YAML'
name: gradle_host
environment:
  sdk: ^3.8.0
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
YAML
cat >> "$host/android/settings.gradle.kts" <<GRADLE
include(":flutterlookin-server")
project(":flutterlookin-server").projectDir = file("$root/android")
GRADLE
echo 'dependencies { debugImplementation(project(":flutterlookin-server")) }' >> "$host/android/app/build.gradle.kts"
cd "$host"
flutter pub get --offline
flutter build apk --debug --no-pub -t lib/native.dart
