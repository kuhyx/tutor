#!/bin/bash

# ============================================================================
# Lean, split release build of the phone app (com.kuhy.tutor).
#
# Why not `flutter build apk --release`: it is one ~2-4 minute action, and
# kuhy's agent sessions cap every action at 60 s. This runs the same Gradle
# build Flutter would, as eight steps that each finish well under the cap and
# reuse each other's outputs (Gradle up-to-date checks + Flutter's assemble
# cache), and makes it leaner on the way:
#   * arm64 only (the Pixel 6a): one AOT snapshot instead of three, no fat APK;
#   * lintVital* skipped (minutes of lint on every release, nothing it checks
#     is acted on here);
#   * C1-only JIT and serial GC for both Gradle JVMs (startup + configuration of
#     a no-op step: 41-47 s -> 13 s at load 15);
#   * the Gradle JVM sized to fit capped.sh's 4 GiB scope. ~/.gradle/
#     gradle.properties (daemon=false, -Xmx5120m) wins over the project file,
#     so the heap has to be set on the command line.
# R8 stays on (~20 s): it is Flutter's release default and what CI ships.
# A warm Gradle daemon is not possible under capped.sh -- its scope (and so
# the daemon) is killed when the step's 60 s RuntimeMaxSec ends.
#
# Usage (one step per invocation, in order; each prints the next):
#   scripts/build_apk.sh prep [--phone SERIAL]   # pub get, Gradle config, versionCode
#   scripts/build_apk.sh kernel                  # Dart -> kernel (the slow half of the Dart compile)
#   scripts/build_apk.sh dart                    # arm64 AOT snapshot + assets (reuses the kernel)
#   scripts/build_apk.sh res                     # resources and assets
#   scripts/build_apk.sh jvm                     # Kotlin/Java, native libs
#   scripts/build_apk.sh libs                    # R8 inputs: library jars, duplicate-class check, profiles
#   scripts/build_apk.sh r8                      # shrink + dex (R8 alone)
#   scripts/build_apk.sh apk                     # package, sign, verify the signer
# Locally wrap each in: CAP_MEM=4G CAP_CPU_PCT=20 ~/.claude/scripts/capped.sh
#
# versionCode: the commit count (+ .versioncode-offset), as CI mints it.
# --phone SERIAL raises it to one above the installed build, through the
# same ceiling-gated rule ~/.claude/scripts/phone_deploy.sh uses, so a local
# build can neither downgrade the phone nor strand it above CI.
# Output: app/build/app/outputs/flutter-apk/app-release.apk
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR
readonly APP_DIR="$REPO_DIR/app"
readonly ANDROID_DIR="$APP_DIR/android"
readonly APK="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
readonly TARGET_PLATFORM="android-arm64"
readonly STEPS=(prep kernel dart res jvm libs r8 apk)
# The shared kuhy release key (CN=kuhy); anything else must not ship.
readonly CANONICAL_SHA256="9dcc2e6c053c44bb0507903b9dd351015ea7d4315b6ee6c853dd8d807b98f846"
readonly PHONE_VERSION_LIB="$HOME/.claude/scripts/lib/phone_deploy_version.sh"

die() { printf 'build_apk: %s\n' "$2" >&2; exit "$1"; }

usage() {
    sed -n '/^# Usage/,/^# Output/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

# The SDK .fvmrc pins, without fvm's own startup cost; CI puts its pinned
# flutter on PATH instead.
flutter_bin() {
    if [[ -n ${FLUTTER:-} ]]; then printf '%s' "$FLUTTER"; return; fi
    local ver="" rc
    for rc in "$APP_DIR/.fvmrc" "$REPO_DIR/.fvmrc"; do
        if [[ -r $rc ]]; then ver=$(jq -r '.flutter // empty' "$rc"); break; fi
    done
    local pinned="$HOME/sdk/fvm/versions/$ver/bin/flutter"
    if [[ -n $ver && -x $pinned ]]; then printf '%s' "$pinned"; return; fi
    command -v flutter || die 2 "no flutter on PATH (set FLUTTER=...)"
}

local_prop() {
    grep -m1 "^$1=" "$ANDROID_DIR/local.properties" | cut -d= -f2- ||
        die 2 "$1 missing from android/local.properties: run the prep step first"
}

pubspec_version() {
    local raw
    raw=$(grep -m1 -E '^version:' "$APP_DIR/pubspec.yaml" | sed -E 's/^version:[[:space:]]*//')
    printf '%s' "${raw%%+*}"
}

# Commit count + offset is what release-apk.yml mints. With a phone, one
# above the installed build, gated by phone_deploy's ceiling (exit 37).
build_number() {
    local serial="$1" offset=0 base
    [[ -r $REPO_DIR/.versioncode-offset ]] && read -r offset < "$REPO_DIR/.versioncode-offset"
    base=$(( $(git -C "$REPO_DIR" rev-list --count HEAD) + offset ))
    if [[ -z $serial ]]; then printf '%s' "$base"; return; fi
    [[ -r $PHONE_VERSION_LIB ]] || die 2 "--phone needs $PHONE_VERSION_LIB"
    # Names the sourced library expects from its entry script.
    # shellcheck disable=SC2034
    SERIAL="$serial" LOCAL_BUILD_HEADROOM=50
    # shellcheck source=/dev/null
    source "$PHONE_VERSION_LIB"
    local next
    next=$(next_build_number "$(app_id)" "$APP_DIR")
    (( next > base )) || next=$base
    printf '%s' "$next"
}

app_id() {
    grep -m1 -oE 'applicationId = "[^"]+"' "$ANDROID_DIR/app/build.gradle.kts" | cut -d'"' -f2
}

step_prep() {
    local serial="$1" flutter number name
    flutter=$(flutter_bin)
    # A placeholder Firebase config compiles into a sign-in button that can
    # never work; fail before spending a build on it.
    if [[ ! -f $APP_DIR/lib/config/firebase_local.dart ]] ||
        grep -q "''" "$APP_DIR/lib/config/firebase_local.dart"; then
        die 3 "lib/config/firebase_local.dart missing or empty: cd app && dart run tool/write_firebase_config.dart"
    fi
    number=$(build_number "$serial")
    name=$(pubspec_version)
    echo "versionCode $number, versionName $name"
    (cd "$APP_DIR" && "$flutter" pub get)
    # Writes gradlew and local.properties (sdk paths, versionCode/Name)
    # exactly as a real `flutter build` would, without building.
    (cd "$APP_DIR" && "$flutter" build apk --config-only --release \
        --target-platform "$TARGET_PLATFORM" \
        --build-number="$number" --build-name="$name")
}

# The -P set `flutter build apk` hands Gradle, derived (not copied) so a
# Flutter bump cannot leave stale defines that re-run the Dart compile.
gradle_args() {
    local flutter json sdk
    flutter=$(flutter_bin)
    json=$("$flutter" --version --machine 2>/dev/null)
    sdk=$(local_prop sdk.dir)
    local -a defines=(
        "FLUTTER_BUILD_NAME=$(local_prop flutter.versionName)"
        "FLUTTER_BUILD_NUMBER=$(local_prop flutter.versionCode)"
        "FLUTTER_VERSION=$(jq -r .frameworkVersion <<<"$json")"
        "FLUTTER_CHANNEL=$(jq -r .channel <<<"$json")"
        "FLUTTER_GIT_URL=$(jq -r .repositoryUrl <<<"$json")"
        "FLUTTER_FRAMEWORK_REVISION=$(jq -r '.frameworkRevision[:10]' <<<"$json")"
        "FLUTTER_ENGINE_REVISION=$(jq -r '.engineRevision[:10]' <<<"$json")"
        "FLUTTER_DART_VERSION=$(jq -r .dartSdkVersion <<<"$json")"
    )
    local encoded="" d ndks
    for d in "${defines[@]}"; do encoded+="${encoded:+,}$(printf '%s' "$d" | base64 -w0)"; done
    ndks=$(find "$sdk/ndk" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort -V | paste -sd, -)
    GRADLE_ARGS=(
        --console=plain --build-cache
        "-Dorg.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=1g -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -XX:CICompilerCount=2 -XX:ReservedCodeCacheSize=256m -Dfile.encoding=UTF-8"
        "-Ptarget-platform=$TARGET_PLATFORM" -Ptarget=lib/main.dart
        # Without it the jni plugin's CMake build runs for all four ABIs, three of
        # which the arm64-only APK drops again.
        -Pandroid.injected.build.abi=arm64-v8a
        -Pbase-application-name=android.app.Application
        "-Pdart-defines=$encoded" -Pdart-obfuscation=false
        -Ptrack-widget-creation=true -Ptree-shake-icons=true
        "-Pflutter.androidSdkRoot=$sdk"
        "-Pflutter.installedNdkVersions=$ndks"
        "-Pflutter.sdkManagerPath=$sdk/cmdline-tools/latest/bin/sdkmanager"
    )
}

# One `flutter assemble` target, run alone and without Gradle. It is the same
# command Flutter's Gradle plugin runs (BaseFlutterTaskHelper.kt) with the same
# defines and output dir, so Flutter's build cache (.dart_tool/flutter_build,
# keyed by the defines) treats the later Gradle run of compileFlutterBuildRelease
# as up to date. Gradle itself costs 30+ s of start-up under load for a task
# that is 13 s of work, and a cold Dart compile is another ~20 s: so the Dart
# half is split in two calls (kernel, aot) that each stay far below the cap.
assemble_target() {
    local flutter encoded a
    flutter=$(flutter_bin)
    gradle_args
    for a in "${GRADLE_ARGS[@]}"; do
        [[ $a == -Pdart-defines=* ]] && encoded=${a#-Pdart-defines=}
    done
    local inter="$APP_DIR/build/app/intermediates/flutter/release"
    mkdir -p "$inter"
    (cd "$APP_DIR" && "$flutter" --quiet assemble --no-version-check \
        --depfile "$inter/flutter_build.d" --output "$inter" \
        -dTargetFile=lib/main.dart -dTargetPlatform=android -dBuildMode=release \
        -dTrackWidgetCreation=true -dTreeShakeIcons=true \
        "--DartDefines=$encoded" \
        -dFlavor= -dAndroidArchs="$TARGET_PLATFORM" -dMinSdkVersion=24 "$1")
}

run_gradle() {
    [[ -x $ANDROID_DIR/gradlew ]] || die 2 "android/gradlew missing: run the prep step first"
    gradle_args
    (cd "$ANDROID_DIR" && ./gradlew "${GRADLE_ARGS[@]}" "$@")
}

apk_sha256() {
    local sdk signer
    sdk=$(local_prop sdk.dir)
    signer=$(find "$sdk/build-tools" -name apksigner -type f | sort -V | tail -1)
    [[ -n $signer ]] || die 2 "apksigner not found under $sdk/build-tools"
    "$signer" verify --print-certs "$APK" |
        sed -nE 's/.*certificate SHA-256 digest: ([0-9a-f]+).*/\1/p' | head -1
}

step_apk() {
    local started sha
    printf -v started '%(%s)T' -1
    # Removed first so that only this step's output can pass the checks below.
    rm -f "$APK"
    run_gradle :app:assembleRelease \
        -x lintVitalAnalyzeRelease -x lintVitalReportRelease -x lintVitalRelease
    # A killed step leaves the previous APK in place; never pass that on.
    if [[ ! -f $APK ]] || (( $(stat -c %Y "$APK") < started )); then
        die 4 "$APK was not rebuilt by this step"
    fi
    sha=$(apk_sha256)
    [[ $sha == "$CANONICAL_SHA256" ]] ||
        die 5 "APK signer SHA-256 $sha is not the kuhy release key (key.properties missing?)"
    echo "OK $APK ($(du -h "$APK" | cut -f1), signer kuhy, versionCode $(local_prop flutter.versionCode))"
}

main() {
    local step="${1:-}" serial=""
    [[ -n $step ]] || usage 2
    shift
    while (( $# > 0 )); do
        case "$1" in
            --phone) serial="${2:?--phone needs a serial}"; shift ;;
            -h|--help) usage 0 ;;
            *) die 2 "unknown option: $1" ;;
        esac
        shift
    done
    # C1-only, serial-GC JVMs for the Gradle client and the forked build JVM: a
    # fresh JVM never gets far enough to profit from C2, and under load its
    # compiler threads were the build. Measured on an all-up-to-date step at
    # load 15: 41-47 s -> 13 s.
    export GRADLE_OPTS="-XX:TieredStopAtLevel=1 -XX:ReservedCodeCacheSize=256m -XX:+UseSerialGC ${GRADLE_OPTS:-}"
    if [[ -z ${JAVA_HOME:-} && -d /usr/lib/jvm/java-21-openjdk ]]; then
        export JAVA_HOME=/usr/lib/jvm/java-21-openjdk
    fi
    case "$step" in
        prep) step_prep "$serial" ;;
        kernel) assemble_target kernel_snapshot_program ;;
        dart) assemble_target "android_aot_bundle_release_$TARGET_PLATFORM" ;;
        res) run_gradle :app:processReleaseResources :app:mergeReleaseAssets ;;
        jvm) run_gradle :app:compileReleaseJavaWithJavac \
                :app:mergeReleaseNativeLibs :app:mergeReleaseJavaResource ;;
        # Everything :minifyReleaseWithR8 depends on, so the r8 call is R8 alone
        # (cold, the two together were 41-59 s under load: too close to 60).
        libs) run_gradle :app:checkReleaseDuplicateClasses :app:mergeReleaseArtProfile \
                :app:expandReleaseArtProfileWildcards :app:extractProguardFiles \
                :app:mergeReleaseGeneratedProguardFiles :app:mergeReleaseStartupProfile \
                :app:mergeReleaseJavaResource ;;
        r8) run_gradle :app:minifyReleaseWithR8 ;;
        apk) step_apk ;;
        -h|--help) usage 0 ;;
        *) die 2 "unknown step: $step (one of: ${STEPS[*]})" ;;
    esac
    local i
    for i in "${!STEPS[@]}"; do
        if [[ ${STEPS[i]} == "$step" && -n ${STEPS[i + 1]:-} ]]; then
            echo "step '$step' done in ${SECONDS}s; next: scripts/build_apk.sh ${STEPS[i + 1]}"
            return 0
        fi
    done
    echo "step '$step' done in ${SECONDS}s"
}

main "$@"
