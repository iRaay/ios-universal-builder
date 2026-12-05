#!/usr/bin/env bash
set -uo pipefail

SRC_DIR="${SRC_DIR:-src}"
BUILD_DIR="${BUILD_DIR:-build}"
USER_SCHEME="${USER_SCHEME:-}"
mkdir -p "$BUILD_DIR"

fail() { echo "::error::$1"; exit 1; }

# ---------- 1) كشف النوع والـ scheme ----------
cd "$SRC_DIR"
WORKSPACE=$(find . -name "*.xcworkspace" -not -path "*/Pods/*" -maxdepth 3 | head -1)
PROJECT=$(find . -name "*.xcodeproj" -not -path "*/Pods/*" -maxdepth 3 | head -1)
[ -n "$WORKSPACE" ] && { T="-workspace"; P="$WORKSPACE"; } || \
{ [ -n "$PROJECT" ] && { T="-project"; P="$PROJECT"; } || fail "لا يوجد مشروع Xcode في المصدر"; }

SCHEME="$USER_SCHEME"
if [ -z "$SCHEME" ]; then
  SCHEME=$(xcodebuild "$T" "$P" -list 2>/dev/null \
    | awk '/Schemes:/{getline; gsub(/^[ \t]+|[ \t]+$/,""); print; exit}')
fi
[ -z "$SCHEME" ] && fail "لم يُعثر على scheme"
echo "::notice::$T=$P scheme=$SCHEME"

# ---------- 2) اسم الـ artifact من الـ scheme المستخدم فعلياً ----------
# "Alamofire iOS" → "Alamofire-iOS" (تنظيف الفراغات والمسارات غير الآمنة)
PROJECT_NAME=$(echo "$SCHEME" | sed -E 's/[[:space:]\/\\]+/-/g')
[ -z "$PROJECT_NAME" ] && PROJECT_NAME="app-unsigned"
echo "PROJECT_NAME=$PROJECT_NAME" >> "$GITHUB_ENV"
echo "::notice::اسم الـ artifact: $PROJECT_NAME (مشتق من scheme: $SCHEME)"

# ---------- 3) ما قبل الطيران: قراءة متطلبات المصدر ----------
REQ_SWIFT=""
if [ -f Package.swift ]; then
  REQ_SWIFT=$(grep -m1 -oE 'swift-tools-version[: ]+[0-9]+\.[0-9]+' Package.swift | grep -oE '[0-9]+\.[0-9]+' || true)
fi
MIN_SWIFT=$(grep -rhoE "Swift compiler versions? below [0-9]+\.[0-9]+" . 2>/dev/null \
  | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -1 || true)
NEED=$(( [ -n "$MIN_SWIFT" ] && echo "$MIN_SWIFT" || echo "$REQ_SWIFT" ))
NEED=$(echo "$NEED" | tr -d ' ')

# ---------- 4) سلسلة Xcode مرشحة (الأحدث أولاً) ----------
XCODES=$(ls -d /Applications/Xcode*.app 2>/dev/null | sort -rV)
[ -z "$XCODES" ] && fail "لا يوجد Xcode مثبّت على الصورة"

sw_of() { "$1/usr/bin/swift" --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1 || echo "0"; }

# ---------- 5) حلقة تكيفية ----------
STATUS="no_match"
for XC in $XCODES; do
  NAME=$(basename "$XC")
  SW=$(sw_of "$XC")
  echo "::group::🔎 محاولة بـ $NAME (Swift $SW)"
  sudo xcode-select -s "$XC"

  SATISFIES=1
  if [ -n "$NEED" ]; then
    SATISFIES=0
    HIGHER=$(printf '%s\n%s\n' "$SW" "$NEED" | sort -V | tail -1)
    [ "$HIGHER" = "$SW" ] && SATISFIES=1
  fi

  if [ "$SATISFIES" -eq 0 ]; then
    echo "⏭️  $NAME: Swift $SW أقل من المطلوب $NEED — تخطٍ"
    echo "::endgroup::"
    continue
  fi

  set -o pipefail
  if xcodebuild archive \
      "$T" "$P" -scheme "$SCHEME" \
      -sdk iphoneos -configuration Release \
      -destination 'generic/platform=iOS' \
      -archivePath "../$BUILD_DIR/app.xcarchive" \
      -derivedDataPath "../$BUILD_DIR/DerivedData" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" \
      CODE_SIGN_ENTITLEMENTS="" AD_HOC_CODE_SIGNING_ALLOWED=YES \
      2>&1 | tee "../$BUILD_DIR/build-$NAME.log" | xcbeautify
  then
    echo "✅ نجح البناء باستخدام $NAME"
    echo "::endgroup::"
    STATUS="success"
    break
  fi

  LOG="../$BUILD_DIR/build-$NAME.log"
  if grep -qiE "Swift compiler versions? below|swift-tools-version" "$LOG" \
     && grep -q "#error" "$LOG"; then
    echo "⚠️  $NAME: الأدوات أقدم من متطلبات المصدر — جرّب التالي"
    STATUS="no_match"
  elif grep -qiE "Unable to find a destination|does not contain a scheme|unsupported.*destination" "$LOG"; then
    echo "⚠️  $NAME: الهدف غير مدعوم — جرّب التالي"
    STATUS="no_match"
  else
    echo "🛑 فشل حقيقي في كود المصدر — إعادة المحاولة بلا فائدة"
    tail -40 "$LOG"
    echo "::endgroup::"
    fail "فشل بناء المصدر نفسه (راجع build-$NAME.log)"
  fi
  echo "::endgroup::"
done

[ "$STATUS" = "success" ] || fail "لا يتوفر أي Xcode يلبّي متطلبات المصدر (الحد المطلوب: ${NEED:-غير محدد})"

# ---------- 6) تغليف IPA باسم الـ scheme ----------
APP=$(find "../$BUILD_DIR/app.xcarchive/Products/Applications" -name "*.app" -maxdepth 1 | head -1)
[ -z "$APP" ] && fail "لم يُنتج .app"
mkdir -p "../$BUILD_DIR/ipa/Payload"
cp -R "$APP" "../$BUILD_DIR/ipa/Payload/"
(cd "../$BUILD_DIR/ipa" && zip -qry "$PWD/$PROJECT_NAME.ipa" Payload)
echo "IPA_SIZE=$(du -h "../$BUILD_DIR/ipa/$PROJECT_NAME.ipa" | cut -f1)" >> "$GITHUB_ENV"
echo "✅ IPA جاهزة: ipa/$PROJECT_NAME.ipa"
