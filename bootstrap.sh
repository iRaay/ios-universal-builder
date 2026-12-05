#!/usr/bin/env bash
set -euo pipefail

# قبول ترخيص Xcode وتفعيله (مطلوب في أول تشغيل)
sudo xcodebuild -license accept 2>/dev/null || true
sudo xcodebuild -runFirstLaunch 2>/dev/null || true

# استخدم Xcode المثبّت افتراضياً على الصورة (أحدث إصدار مستقر)
# لتثبيت إصدار محدد ألغِ التعليق عن الأسطر التالية وتحقق من التوفر عبر:
# ls /Applications/ | grep Xcode
# XCODE="16.4"
# sudo xcode-select -s "/Applications/Xcode_${XCODE}.app" 2>/dev/null || true

xcodebuild -version
xcodebuild -showsdks | grep -i iosos || true

gem install cocoapods -v "1.15.2" --user-install --no-document || \
  sudo gem install cocoapods -v "1.15.2" --no-document

brew install xcbeautify 2>/dev/null || true

echo "✅ البيئة المثبّتة جاهزة"
