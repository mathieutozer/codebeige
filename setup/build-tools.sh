#!/bin/bash
# Called by setup.py after prerequisites and an exclusive installation lock are acquired.
set -euo pipefail
root=$1
kind=$2
pin=$3
jobs=$4
case "$root" in *[[:space:]]*) echo 'Retro68 upstream requires a build root without whitespace.' >&2; exit 2;; esac
mkdir -p "$root/sources" "$root/builds"

checkout() {
  local url=$1 dest=$2 revision=$3
  if [[ ! -d "$dest/.git" ]]; then
    if [[ -e "$dest" ]]; then echo "Refusing to replace $dest" >&2; exit 2; fi
    git init "$dest"
    git -C "$dest" remote add origin "$url"
  fi
  # A disconnected first fetch leaves an initialized repository without HEAD.
  if ! git -C "$dest" rev-parse --verify HEAD >/dev/null 2>&1; then
    git -C "$dest" fetch --depth 1 origin "$revision"
    git -C "$dest" checkout --detach FETCH_HEAD
  fi
  [[ $(git -C "$dest" rev-parse HEAD) == "$revision" ]] || {
    echo "Source revision differs from profile: $dest" >&2; exit 2;
  }
  git -C "$dest" submodule update --init --recursive --depth 1
}

if [[ "$kind" == retro68 ]]; then
  source="$root/sources/Retro68-$pin"
  build="$root/builds/Retro68-$pin"
  checkout https://github.com/autc04/Retro68.git "$source" "$pin"
  mkdir -p "$build"
  # Limit CPU use without altering the upstream tracked script. Keep intermediate
  # files so an interrupted invocation can reuse compiled objects on the next run.
  python3 - "$source" "$jobs" <<'PY'
import pathlib,sys
root=pathlib.Path(sys.argv[1]); jobs=int(sys.argv[2])
script=(root/'build-toolchain.bash').read_text()
old='BUILD_JOBS=$(nproc || sysctl -n hw.activecpu)'
if script.count(old)!=1: raise SystemExit('Pinned Retro68 build script no longer matches recipe')
(root/'.beige-build-toolchain.bash').write_text(script.replace(old,f'BUILD_JOBS={jobs}'))
PY
  cd "$build"
  export CMAKE_BUILD_PARALLEL_LEVEL="$jobs"
  bash "$source/.beige-build-toolchain.bash" --no-ppc --multiversal
elif [[ "$kind" == macemu ]]; then
  source="$root/sources/macemu-$pin"
  checkout https://github.com/mathieutozer/macemu.git "$source" "$pin"
  cd "$source/BasiliskII/src/Unix"
  NO_CONFIGURE=1 bash ./autogen.sh
  # cxmon includes K&R C definitions, which Clang's C23 default no longer accepts.
  CFLAGS="-O2 -std=gnu11" ./configure --enable-sdl-video --enable-sdl-audio --with-sdl2 --without-gtk --disable-jit-compiler
  make -j"$jobs"
else
  echo "Unknown build kind: $kind" >&2
  exit 2
fi
