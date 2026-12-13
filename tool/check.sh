#!/bin/sh
set -eu
dart format lib test example/lib
flutter analyze --no-pub
flutter test --no-pub
