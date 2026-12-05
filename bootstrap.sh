#!/usr/bin/env bash
set -euo pipefail

sudo xcodebuild -license accept 2>/dev/null || true
sudo xcodebuild -runFirstLaunch 2>/dev/null || true

# لا نفرض إصداراً: نكتشف ما هو متوفر ونبلغ عنه؛ الاختيار النهائي يحدث في adaptive_build.sh
echo "### متوفرة من Xcode:" >> "$GITHUB_STEP_SUMMARY"
ls -d /Applications/Xcode*.app 2>/dev/null | sort -V | while read -r x; do
  v=$("/usr/bin/xcodebuild" -project /dev/null -version 2>/dev/null || true)
  echo "- \`$(basename "$x")\`" >> "$GITHUB_STEP_SUMMARY"
done

# Xcode الافتراضي = الأحدث (adaptive_build سيعيد الترتيب حسب حاجة المصدر)
NEWEST=$(ls -d /Applications/Xcode*.app 2>/dev/null | sort -V | tail -1)
sudo xcode-select -s "$NEWEST"
xcodebuild -version
swift --version || true

gem install cocoapods -v "1.15.2" --user-install --no-document || \
  sudo gem install cocoapods -v "1.15.2" --no-document
brew install xcbeautify 2>/dev/null || true

echo "✅ البيئة جاهزة — الاختيار التكيفي في مرحلة البناء"
