#!/usr/bin/env bash
# soe-port audio/godot-host — build the SoeAudio GDExtension (port-086, web port-117).
#
#   build.sh [--web [threads|nothreads|both]] [OUTDIR]
#
# Builds the extension with SCons (godot-cpp 4.x) and copies the libraries to
# OUTDIR (default: native/audio/bin/ of this checkout, the directory
# native/audio/soe_audio.gdextension names; gitignored there). Every build
# product stays out of git: SCons writes build/, project/bin/ and
# .sconsign.dblite here (all gitignored by ./.gitignore).
#
# Desktop (the default): template_debug, linux x86_64,
# use_static_cpp=no (this host ships no libstdc++.a) ->
# libsoe_audio.linux.template_debug.x86_64.so.
#
# --web (port-117): the web side modules the browser leg needs, built with
# emscripten for Godot's official 4.7 dlink web templates:
#   libsoe_audio.web.template_release.wasm32.nothreads.so   (threads=no)
#   libsoe_audio.web.template_release.wasm32.so             (threads=yes)
# The web build REFUSES, naming why, when em++ is missing or is not 4.0.20:
# the side-module ABI must match the emscripten of the export templates
# (4.7.1 templates = emcc 4.0.20, the Godot build-containers pin). em++ comes
# from PATH; with EMSDK=<an emsdk dir> its emsdk_env.sh is sourced first (the
# shared spike install is usable read-only that way).
#
# The web build compiles against a PRIVATE copy of the godot-cpp checkout
# (default $SOE_WEB_CPP, else ~/.local/share/evermore/web/godot-cpp — never
# inside a repo), rsync'd without bin/ and objects from the resolved checkout
# so web objects never land in the shared checkout. The copy is keyed to the
# checkout's commit; a new commit clears its stale build. The desktop build
# keeps ./godot-cpp.
#
# godot-cpp: ./godot-cpp (gitignored) must be a godot-cpp 4.x checkout with
# its static library built. The desktop build resolves the checkout itself:
# an existing ./godot-cpp wins (godot_cpp_from=local); else GODOT_CPP=<checkout>
# and ./godot-cpp becomes a symlink to it (env); else the shared checkout at
# $HOME/.local/share/evermore/workspace/godot-cpp, when it holds a SConstruct,
# gets the same symlink (shared); else the build refuses, naming the three
# places. Neither an explicit GODOT_CPP nor an existing ./godot-cpp is ever
# replaced by the fallback. The web copy's source resolves to GODOT_CPP, then
# ./godot-cpp, then ~/.local/share/evermore/workspace/godot-cpp.
#
# Prints: `godot-host build so=<path> md5=<md5> godot_cpp=<commit>
# godot_cpp_from=<local|env|shared>` per desktop library (`variant=<v>
# emcc=4.0.20` instead of godot_cpp_from on web libraries).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"

WEB=0
WEB_VARIANT=both
OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --web)
      WEB=1
      if [ "${2:-}" = "threads" ] || [ "${2:-}" = "nothreads" ] || [ "${2:-}" = "both" ]; then
        WEB_VARIANT="$2"; shift
      fi
      ;;
    --debug)
      echo "godot-host build REFUSED: --debug is not an option (the desktop build stays template_debug; the web build is template_release)" >&2
      exit 2
      ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    -*)
      echo "godot-host build REFUSED: unknown option $1 (usage: build.sh [--web [threads|nothreads|both]] [OUTDIR])" >&2
      exit 2
      ;;
    *)
      if [ -n "$OUT" ]; then
        echo "godot-host build REFUSED: two output directories ($OUT and $1)" >&2
        exit 2
      fi
      OUT="$1"
      ;;
  esac
  shift
done
OUT="${OUT:-$REPO/native/audio/bin}"

build_desktop() {
  # The godot-cpp checkout: an existing ./godot-cpp wins; else GODOT_CPP
  # (./godot-cpp becomes a symlink to it); else the shared checkout, when it
  # holds a SConstruct (the same symlink); else refuse, naming the three
  # places. Neither an explicit GODOT_CPP nor an existing ./godot-cpp is
  # ever replaced by the fallback.
  local cpp_from
  if [ -e "$HERE/godot-cpp" ]; then
    cpp_from=local
  elif [ -n "${GODOT_CPP:-}" ]; then
    cpp_from=env
    ln -s "$GODOT_CPP" "$HERE/godot-cpp"
  elif [ -f "$HOME/.local/share/evermore/workspace/godot-cpp/SConstruct" ]; then
    cpp_from=shared
    ln -s "$HOME/.local/share/evermore/workspace/godot-cpp" "$HERE/godot-cpp"
  else
    echo "godot-host build REFUSED: no godot-cpp checkout found (looked at ./godot-cpp, \$GODOT_CPP, \$HOME/.local/share/evermore/workspace/godot-cpp)"
    exit 2
  fi
  [ -f "$HERE/godot-cpp/SConstruct" ] || { echo "godot-host build REFUSED: $HERE/godot-cpp is not a godot-cpp checkout"; exit 2; }
  local cpp_rev
  cpp_rev="$(git -C "$HERE/godot-cpp/" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  (cd "$HERE" && scons -j"${JOBS:-16}" platform=linux target=template_debug arch=x86_64 use_static_cpp=no)
  mkdir -p "$OUT"
  local so="libsoe_audio.linux.template_debug.x86_64.so"
  cp "$HERE/project/bin/$so" "$OUT/$so"
  echo "godot-host build so=$OUT/$so md5=$(md5sum "$OUT/$so" | cut -d' ' -f1) godot_cpp=$cpp_rev godot_cpp_from=$cpp_from"
}

# em++ 4.0.20 or a named refusal (the side-module ABI must match the 4.7.1
# export templates' emscripten)
web_emcc() {
  if [ -n "${EMSDK:-}" ]; then
    # shellcheck disable=SC1091
    source "$EMSDK/emsdk_env.sh" > /dev/null 2>&1 || true
  fi
  command -v em++ > /dev/null 2>&1 || {
    echo "godot-host web REFUSED: no em++ in PATH (set EMSDK=<emsdk dir> or put emcc 4.0.20 on PATH)" >&2
    exit 2
  }
  local v
  v="$(em++ --version | head -1)"
  case "$v" in
    *" 4.0.20"*) ;;
    *)
      local ver
      ver="$(printf '%s\n' "$v" | tr ' ' '\n' | grep -m1 -E '^[0-9]+\.[0-9]+' || true)"
      echo "godot-host web REFUSED: emcc ${ver:-unknown} is not 4.0.20 (the side-module ABI must match the 4.7.1 export templates' emscripten)" >&2
      exit 2
      ;;
  esac
}

build_web() {
  local variant="$1" threads_flag="$2"
  web_emcc
  local src="${GODOT_CPP:-}"
  if [ -z "$src" ] && [ -e "$HERE/godot-cpp" ]; then
    src="$(cd "$HERE/godot-cpp" 2>/dev/null && pwd || true)"
  fi
  if [ -z "$src" ] || [ ! -f "$src/SConstruct" ]; then
    src="$HOME/.local/share/evermore/workspace/godot-cpp"
  fi
  if [ ! -f "$src/SConstruct" ]; then
    echo "godot-host web REFUSED: no godot-cpp checkout to copy (set GODOT_CPP=<checkout>)" >&2
    exit 2
  fi
  local web_cpp="${SOE_WEB_CPP:-$HOME/.local/share/evermore/web/godot-cpp}"
  mkdir -p "$web_cpp"
  local pin
  pin="$(git -C "$src" rev-parse HEAD 2>/dev/null || echo nopin)"
  if [ -f "$web_cpp/.soe-web-pin" ] && [ "$(cat "$web_cpp/.soe-web-pin")" != "$pin" ]; then
    rm -rf "$web_cpp/bin" "$web_cpp"/.sconsign*   # a stale build of another commit
  fi
  rsync -a --exclude bin --exclude '*.o' --exclude '*.os' --exclude '.sconsign*' --exclude .git "$src/" "$web_cpp/"
  echo "$pin" > "$web_cpp/.soe-web-pin"
  (cd "$HERE" && scons -j"${JOBS:-16}" platform=web target=template_release threads="$threads_flag" godot_cpp_dir="$web_cpp")
  local so="libsoe_audio.web.template_release.wasm32.so"
  [ "$variant" = "nothreads" ] && so="libsoe_audio.web.template_release.wasm32.nothreads.so"
  mkdir -p "$OUT"
  cp "$HERE/project/bin/$so" "$OUT/$so"
  echo "godot-host build so=$OUT/$so md5=$(md5sum "$OUT/$so" | cut -d' ' -f1) godot_cpp=$(git -C "$src" rev-parse --short HEAD 2>/dev/null || echo unknown) variant=$variant emcc=4.0.20"
}

if [ "$WEB" = "1" ]; then
  case "$WEB_VARIANT" in
    nothreads) build_web nothreads no ;;
    threads)   build_web threads yes ;;
    both)      build_web nothreads no; build_web threads yes ;;
  esac
  exit 0
fi
build_desktop
