#!/usr/bin/env bash
set -uo pipefail

SRC_DIR="${SRC_DIR:-src}"
BUILD_DIR="${BUILD_DIR:-build}"
USER_SCHEME="${USER_SCHEME:-}"
mkdir -p "$BUILD_DIR"

fail() { echo "::error::$1"; exit 1; }

# ---------- 1) كشف النوع ----------
cd "$SRC_DIR"
WORKSPACE=$(find . -name "*.xcworkspace" -not -path "*/Pods/*" -maxdepth 3 | head -1)
PROJECT=$(find . -name "*.xcodeproj" -not -path "*/Pods/*" -maxdepth 3 | head -1)
[ -n "$WORKSPACE" ] && { T="-workspace"; P="$WORKSPACE"; } || \
{ [ -n "$PROJECT" ] && { T="-project"; P="$PROJECT"; } || fail "لا يوجد مشروع Xcode في المصدر"; }

BASE=$(basename "$P" | sed -E 's/\.xc(workspace|proj)$//')

# ---------- 2) كشف scheme بذكاء: فضّل سكيمة المشروع واستبعد سكيمات التبعيات ----------
SCHEMES=$(xcodebuild "$T" "$P" -list 2>/dev/null | awk '/Schemes:/{f=1;next} /^$/{f=0} f{gsub(/^[ \t]+|[ \t]+$/,""); print}')
[ -z "$SCHEMES" ] && fail "لم يُعثر على أي scheme"

SCHEME="$USER_SCHEME"
if [ -z "$SCHEME" ]; then
  # أولاً: سكيمة تحمل اسم المشروع تماماً
  SCHEME=$(echo "$SCHEMES" | grep -ix "$BASE" | head -1 || true)
  # ثانياً: أول سكيمة لا تخص Pods أو التبعيات
  if [ -z "$SCHEME" ]; then
    SCHEME=$(echo "$SCHEMES" | grep -viE '^(Pods|pods[-_ ]|Alamofire|SnapKit|Kingfisher)' | head -1 || true)
  fi
  # أخيراً: أول سكيمة على القائمة
  [ -z "$SCHEME" ] && SCHEME=$(echo "$SCHEMES" | head -1)
fi
[ -z "$SCHEME" ] && fail "لم يُعثر على scheme"
echo "::notice::$T=$P scheme=$SCHEME (المتاح: $(echo "$SCHEMES" | tr '\n' ', '))"

# ---------- 3) اسم الـ artifact من الـ scheme المستخدم فعلياً ----------
PROJECT_NAME=$(echo "$SCHEME" | sed -E 's/[[:space:]\/\\]+/-/g')
[ -z "$PROJECT_NAME" ] && PROJECT_NAME="app-unsigned"
echo "PROJECT_NAME=$PROJECT_NAME" >> "$GITHUB_ENV"
echo "::notice::اسم الـ artifact: $PROJECT_NAME (مشتق من scheme: $SCHEME)"

# ---------- 4) قراءة متطلبات Swift من المصدر ----------
NEED=""
if [ -f Package.swift ]; then
  V=$(grep -m1 -oE 'swift-tools-version[: ]*[0-9]+\.[0-9]+' Package.swift | grep -oE '[0-9]+\.[0-9]+' || true)
  [ -n "$V" ] && NEED="$V"
fi
V=$(grep -rhoE "Swift compiler versions? below [0-9]+\.[0-9]+" . 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -1 || true)
if [ -n "$V" ]; then
  NEED="$V"   # الحد من #error أقوى من tools-version
fi
echo "::notice::الحد الأدنى Swift المطلوب: ${NEED:-غير محدد}"

# ---------- 5) سلسلة Xcode المرشحة ----------
XCODES=$(ls -d /Applications/Xcode*.app 2>/dev/null | sort -rV)
[ -z "$XCODES" ] && fail "لا يوجد Xcode مثبّت على الصورة"

sw_of() {
  V=$("$1/usr/bin/swift" --version 2>&1 | grep -oE 'Swift version [0-9]+(\.[0-9]+)*' | grep -oE '[0-9]+(\.[0-9]+)*' | head -1 || true)
  echo "${V:-0}"
}

# ---------- 6) الحلقة التكيفية ----------
STATUS="no_match"
for XC in $XCODES; do
  NAME=$(basename "$XC")
  SW=$(sw_of "$XC")
  echo "::group::🔎 محاولة بـ $NAME (Swift ${SW} وإن كان غير معروف سنجرّب)"
  sudo xcode-select -s "$XC"

  # التخطي فقط إذا كنا متأكدين أن الإصدار أقل من المطلوب
  if [ -n "$NEED" ] && [ "$SW" != "0" ]; then
    HIGHER=$(printf '%s\n%s\n' "$SW" "$NEED" | sort -V | tail -1)
    if [ "$HIGHER" != "$SW" ]; then
      echo "⏭️  $NAME: Swift $SW أقل من المطلوب $NEED — تخطٍ"
      echo "::endgroup::"
      continue
    fi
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
    # تحقق أن الناتج تطبيق وليس framework
    APP=$(find "../$BUILD_DIR/app.xcarchive/Products/Applications" -name "*.app" -maxdepth 1 2>/dev/null | head -1)
    if [ -n "$APP" ]; then
      echo "✅ نجح البناء باستخدام $NAME"
      echo "::endgroup::"
      STATUS="success"
      break
    fi
    echo "⚠️  $NAME: سكيمة $SCHEME أنتجت framework وليس تطبيقاً — جرّب سكيمة أخرى"
    echo "::endgroup::"
    # ارجع للقائمة واختر سكيمة مختلفة في الدورة التالية
    SCHEMES=$(echo "$SCHEMES" | grep -vx "$SCHEME" || true)
    SCHEME=$(echo "$SCHEMES" | head -1)
    [ -z "$SCHEME" ] && fail "لا توجد سكيمة أخرى تنتج تطبيقاً"
    PROJECT_NAME=$(echo "$SCHEME" | sed -E 's/[[:space:]\/\\]+/-/g')
    echo "PROJECT_NAME=$PROJECT_NAME" >> "$GITHUB_ENV"
    continue
  fi

  LOG="../$BUILD_DIR/build-$NAME.log"
  if grep -qiE "Swift compiler versions? below|#error" "$LOG" && grep -qiE "swift" "$LOG"; then
    echo "⚠️  $NAME: أدوات أقدم من متطلبات المصدر — جرّب التالي"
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

# ---------- 7) تغليف IPA ----------
APP=$(find "../$BUILD_DIR/app.xcarchive/Products/Applications" -name "*.app" -maxdepth 1 | head -1)
[ -z "$APP" ] && fail "لم يُنتج .app"
mkdir -p "../$BUILD_DIR/ipa/Payload"
cp -R "$APP" "../$BUILD_DIR/ipa/Payload/"
(cd "../$BUILD_DIR/ipa" && zip -qry "$PWD/$PROJECT_NAME.ipa" Payload)
echo "IPA_SIZE=$(du -h "../$BUILD_DIR/ipa/$PROJECT_NAME.ipa" | cut -f1)" >> "$GITHUB_ENV"
echo "✅ IPA جاهزة: ipa/$PROJECT_NAME.ipa"
