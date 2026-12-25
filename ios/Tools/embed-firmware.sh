#!/bin/sh
# Each board's pio build, under the name the app looks for. The app picks the one
# whose chip matches the connected sensor (FirmwareUpdate.chipName).
# firmware/.pio is not in git, so a git worktree has no builds of its own: there the
# main checkout's are used (as firmwareBuild in android/app/build.gradle.kts does).
# This reads outside the declared inputs, so the target runs scripts unsandboxed.
BUILD="${SRCROOT}/../firmware/.pio/build"
MAIN=""
if [ -f "${SRCROOT}/../.git" ]; then
  # "gitdir: <main>/.git/worktrees/<name>"
  GITDIR=$(sed -n 's/^gitdir: *//p' "${SRCROOT}/../.git")
  MAIN=$(cd "${SRCROOT}/.." && cd "$GITDIR/../../.." 2>/dev/null && pwd)
fi
DEST="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
mkdir -p "$DEST"
embed() {
  SOURCE="$BUILD/$1/firmware.bin"
  if [ ! -f "$SOURCE" ] && [ -n "$MAIN" ]; then
    SOURCE="$MAIN/firmware/.pio/build/$1/firmware.bin"
  fi
  if [ -f "$SOURCE" ]; then
    cp "$SOURCE" "$DEST/$2"
  else
    rm -f "$DEST/$2"
  fi
}
embed m5stack-cardputer-adv firmware.bin
embed esp32-c5-n4 firmware-esp32-c5.bin
embed esp32-wroom32-ch340 firmware-esp32.bin
