#!/bin/sh
# Each board's pio build, under the name the app looks for (SensorFirmware.Board.bundledFile).
# The app picks the one for the connected board, told by its chip and name.
# firmware/.pio is not in git, so a git worktree has no builds of its own: there the
# main checkout's are used (as firmwareBuild in android/app/build.gradle.kts does).
# Only a build of the version in firmware/src/main.cpp is taken. An older one stops a build for a
# device; one for the simulator, which has no Bluetooth to send it over, goes on without it.
# This reads outside the declared inputs, so the target runs scripts unsandboxed.
BUILD="${SRCROOT}/../firmware/.pio/build"
SOURCES="${SRCROOT}/../firmware/src/main.cpp"
MAIN=""
if [ -f "${SRCROOT}/../.git" ]; then
  # "gitdir: <main>/.git/worktrees/<name>"
  GITDIR=$(sed -n 's/^gitdir: *//p' "${SRCROOT}/../.git")
  MAIN=$(cd "${SRCROOT}/.." && cd "$GITDIR/../../.." 2>/dev/null && pwd)
fi
DEST="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
VERSION=$(sed -n 's/.*"SPECTRA-FW:\([0-9.]*\)".*/\1/p' "$SOURCES")
if [ -z "$VERSION" ]; then
  echo "error: no SPECTRA-FW version in $SOURCES"
  exit 1
fi
FAILED=0
mkdir -p "$DEST"
embed() {
  NAME="$2"
  STALE=""
  for SOURCE in "$BUILD/$1/firmware.bin" "${MAIN:+$MAIN/firmware/.pio/build/$1/firmware.bin}"; do
    [ -f "$SOURCE" ] || continue
    BUILT=$(LC_ALL=C grep -aoE 'SPECTRA-FW:[0-9.]+' "$SOURCE" | head -n 1 | cut -d: -f2)
    if [ "$BUILT" = "$VERSION" ]; then
      cp "$SOURCE" "$DEST/$NAME"
      return
    fi
    STALE="${STALE:-$SOURCE is firmware ${BUILT:-without a version}, the sources are $VERSION}"
  done
  rm -f "${DEST:?}/${NAME:?}"
  [ -n "$STALE" ] || return
  if [ "$PLATFORM_NAME" = "iphonesimulator" ]; then
    echo "warning: $STALE. Left out of the app."
  else
    echo "error: $STALE. Run 'pio run -e $1' in firmware/, or delete that build to make the app without it."
    FAILED=1
  fi
}
embed m5stack-cardputer-adv firmware.bin
embed esp32-s3-n8 firmware-esp32-s3-n8.bin
embed esp32-c5-n4 firmware-esp32-c5.bin
embed esp32-wroom32-ch340 firmware-esp32.bin
exit $FAILED
