#!/usr/bin/env bash
set -euo pipefail

# تثبيت الإصدارات المقفلة - بيئة مُثبَّتة قابلة لإعادة الإنتاج
XCODE="15.4"
sudo xcode-select -s "/Applications/Xcode_${XCODE}.app" 2>/dev/null || true
xcodebuild -version

gem install cocoapods -v "1.15.2" --user-install --no-document || \
  sudo gem install cocoapods -v "1.15.2" --no-document
brew install xcbeautify 2>/dev/null || true

echo "✅ البيئة المثبّتة جاهزة"

