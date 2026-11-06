#!/bin/bash
# retro68.sh — Shared build script for Classic Mac 68k/PPC apps.
# Used by both the Nova Retro68 extension and Code Beige.
#
# Usage: retro68.sh <command> <app-dir> [options]
#
# Commands:
#   build    Build the app (cmake configure if needed, then make)
#   clean    Remove the build directory
#   run      Build, then launch in BasiliskII emulator
#
# Options:
#   --release    Use release build configuration
#   --ppc        Build for PowerPC instead of 68k
#
# Environment variables (override defaults):
#   RETRO68_TOOLCHAIN        68k toolchain cmake file
#   RETRO68_PPC_TOOLCHAIN    PPC toolchain cmake file
#   RETRO68_SHARED_FOLDER    Emulator shared folder (default: ~/68kShared)
#   RETRO68_PPC_SHARED       PPC shared folder (default: ~/PPCShared)
#   RETRO68_BASILISK         BasiliskII.app path
#   RETRO68_LAUNCH_SCRIPT    launch_app.py path
#   RETRO68_AUTOMATION_SOCKET  Automation socket name (default: basilisk_auto)

set -euo pipefail

# --- Defaults (matching Nova extension) ---
TOOLCHAIN_68K="${RETRO68_TOOLCHAIN:-$HOME/.retro68/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake}"
TOOLCHAIN_PPC="${RETRO68_PPC_TOOLCHAIN:-$HOME/.retro68/Retro68-build/toolchain/powerpc-apple-macos/cmake/retroppc.toolchain.cmake}"
SHARED_FOLDER="${RETRO68_SHARED_FOLDER:-$HOME/68kShared}"
PPC_SHARED="${RETRO68_PPC_SHARED:-$HOME/PPCShared}"
BASILISK_APP="${RETRO68_BASILISK:-$HOME/code/macemu/BasiliskII/BasiliskII.app}"
LAUNCH_SCRIPT="${RETRO68_LAUNCH_SCRIPT:-$HOME/code/macemu/BasiliskII/src/Unix/launch_app.py}"
AUTOMATION_SOCKET="${RETRO68_AUTOMATION_SOCKET:-basilisk_auto}"
DEPLOY_HOST="${RETRO68_DEPLOY_HOST:-}"

# --- Parse arguments ---
COMMAND="${1:-}"
APP_DIR="${2:-}"
RELEASE=false
PPC=false

shift 2 2>/dev/null || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --release) RELEASE=true ;;
    --ppc) PPC=true ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

if [[ -z "$COMMAND" || -z "$APP_DIR" ]]; then
  echo "Usage: retro68.sh <build|clean|run|deploy> <app-dir> [--release] [--ppc]" >&2
  echo "  deploy requires RETRO68_DEPLOY_HOST env var (e.g. user@hostname)" >&2
  exit 1
fi

# Resolve app directory to absolute path
APP_DIR="$(cd "$APP_DIR" && pwd)"

# --- Detect target name from CMakeLists.txt ---
CMAKE_FILE="$APP_DIR/CMakeLists.txt"
if [[ ! -f "$CMAKE_FILE" ]]; then
  echo "Error: CMakeLists.txt not found in $APP_DIR" >&2
  exit 1
fi

TARGET_NAME=$(grep -oE 'add_application\s*\(\s*\w+' "$CMAKE_FILE" | head -1 | grep -oE '\w+$')
if [[ -z "$TARGET_NAME" ]]; then
  echo "Error: No add_application() found in $CMAKE_FILE" >&2
  exit 1
fi

# --- Determine build directory and toolchain ---
if $PPC; then
  TOOLCHAIN="$TOOLCHAIN_PPC"
  if $RELEASE; then
    BUILD_DIR="$APP_DIR/build-ppc-release"
    BUILD_TYPE="Release"
    RELEASE_FLAG="ON"
  else
    BUILD_DIR="$APP_DIR/build-ppc"
    BUILD_TYPE="Debug"
    RELEASE_FLAG="OFF"
  fi
  TARGET_SHARED="$PPC_SHARED"
else
  TOOLCHAIN="$TOOLCHAIN_68K"
  if $RELEASE; then
    BUILD_DIR="$APP_DIR/build-release"
    BUILD_TYPE="Release"
    RELEASE_FLAG="ON"
  else
    BUILD_DIR="$APP_DIR/build"
    BUILD_TYPE="Debug"
    RELEASE_FLAG="OFF"
  fi
  TARGET_SHARED="$SHARED_FOLDER"
fi

# Detect Classic root directory (parent of Apps/)
# Walk up from APP_DIR to find a directory whose basename's parent contains Apps/
CLASSIC_DIR="$(dirname "$(dirname "$APP_DIR")")"

# --- Functions ---

do_build() {
  echo "=== Building $TARGET_NAME ($BUILD_TYPE) ==="
  mkdir -p "$BUILD_DIR"
  cd "$BUILD_DIR"

  # Configure cmake if not already done
  if [[ ! -f Makefile ]]; then
    echo "--- Configuring cmake ---"
    cmake .. \
      -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" \
      -DCMAKE_BUILD_TYPE="$BUILD_TYPE" \
      -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
      -DRELEASE_BUILD="$RELEASE_FLAG"
  fi

  # Build
  make

  # Symlink compile_commands.json to Classic root for clangd
  ln -sf "$BUILD_DIR/compile_commands.json" "$CLASSIC_DIR/compile_commands.json" 2>/dev/null || true

  # Analyze binary for structural issues (68k only)
  if ! $PPC; then
    ANALYZE_SCRIPT="$CLASSIC_DIR/bin/analyze-68k-binary.py"
    BIN_FILE="$BUILD_DIR/$TARGET_NAME.bin"
    if [[ -f "$ANALYZE_SCRIPT" && -f "$BIN_FILE" ]]; then
      echo "--- Analyzing binary structure ---"
      python3 "$ANALYZE_SCRIPT" "$BIN_FILE" --quiet || true
    fi
  fi

  # Copy to shared folder
  mkdir -p "$TARGET_SHARED"
  if $PPC; then
    if [[ -f "$BUILD_DIR/$TARGET_NAME.APPL" ]]; then
      cp "$BUILD_DIR/$TARGET_NAME.APPL" "$TARGET_SHARED/$TARGET_NAME"
      echo "=== Copied $TARGET_NAME.APPL to $TARGET_SHARED ==="
    fi
    if [[ -f "$BUILD_DIR/$TARGET_NAME.bin" ]]; then
      cp "$BUILD_DIR/$TARGET_NAME.bin" "$TARGET_SHARED/$TARGET_NAME.bin"
      echo "=== Copied $TARGET_NAME.bin to $TARGET_SHARED ==="
    fi
  else
    if [[ -f "$BUILD_DIR/$TARGET_NAME.bin" ]]; then
      cp "$BUILD_DIR/$TARGET_NAME.bin" "$TARGET_SHARED/$TARGET_NAME.bin"
      echo "=== Copied $TARGET_NAME.bin to $TARGET_SHARED ==="
    fi
  fi

  echo "=== Build successful ==="
}

do_clean() {
  echo "=== Cleaning $BUILD_DIR ==="
  rm -rf "$BUILD_DIR"
  echo "Cleaned build directory"
}

do_run() {
  do_build

  echo "=== Launching in emulator ==="

  # Kill existing BasiliskII if running
  if pgrep -x BasiliskII > /dev/null 2>&1; then
    echo "Stopping existing BasiliskII..."
    pkill -x BasiliskII
    sleep 1
  fi

  echo "Launching BasiliskII..."
  "$BASILISK_APP/Contents/MacOS/BasiliskII" --automation "$AUTOMATION_SOCKET" &
  sleep 6

  python3 "$LAUNCH_SCRIPT" "$TARGET_NAME" --socket "$AUTOMATION_SOCKET" --folder Unix
  echo "=== App launched in emulator ==="
}

do_deploy() {
  if [[ -z "${DEPLOY_HOST:-}" ]]; then
    echo "Error: deploy requires RETRO68_DEPLOY_HOST env var (e.g. user@hostname)" >&2
    exit 1
  fi

  do_build

  echo "=== Deploying to $DEPLOY_HOST ==="

  local APPL_FILE="$BUILD_DIR/$TARGET_NAME.APPL"
  if [[ ! -f "$APPL_FILE" ]]; then
    echo "Error: Built .APPL not found at $APPL_FILE" >&2
    exit 1
  fi

  local SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=10"
  local ZIP_FILE="/tmp/${TARGET_NAME}_deploy.zip"

  echo "--- Packaging $TARGET_NAME.APPL with resource forks ---"
  rm -f "$ZIP_FILE"
  ditto -ck --rsrc "$APPL_FILE" "$ZIP_FILE"

  echo "--- Removing old files on $DEPLOY_HOST ---"
  ssh $SSH_OPTS "$DEPLOY_HOST" "mkdir -p ~/Apps && rm -f ~/Apps/$TARGET_NAME.APPL ~/Apps/$TARGET_NAME.bin"

  echo "--- Copying to $DEPLOY_HOST:~/Apps/ ---"
  scp $SSH_OPTS "$ZIP_FILE" "$DEPLOY_HOST:~/Apps/${TARGET_NAME}_deploy.zip"

  echo "--- Extracting on $DEPLOY_HOST ---"
  ssh $SSH_OPTS "$DEPLOY_HOST" "cd ~/Apps && ditto -xk ${TARGET_NAME}_deploy.zip . && rm ${TARGET_NAME}_deploy.zip"

  rm -f "$ZIP_FILE"

  echo "--- Launching on $DEPLOY_HOST ---"
  ssh $SSH_OPTS "$DEPLOY_HOST" "open ~/Apps/$TARGET_NAME.APPL"

  echo "=== Deployed and launched on $DEPLOY_HOST ==="
}

# --- Dispatch ---
case "$COMMAND" in
  build)  do_build ;;
  clean)  do_clean ;;
  run)    do_run ;;
  deploy) do_deploy ;;
  *)
    echo "Unknown command: $COMMAND" >&2
    echo "Usage: retro68.sh <build|clean|run|deploy> <app-dir> [--release] [--ppc]" >&2
    exit 1
    ;;
esac
