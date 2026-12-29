#!/bin/bash
# GGeo Client — one-click installer monitor (macOS).
# Step machine from docs/INSTALLER-DESIGN.md: Detect -> Act -> Verify.
# Env: GGEO_DRYRUN=1 (print only), GGEO_INSTALLER_NOLAUNCH=1 (skip `open`).
set -u

LOG="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ggeo-install.log"
exec > >(tee -a "$LOG") 2>&1

DRYRUN="${GGEO_DRYRUN:-0}"
NOLAUNCH="${GGEO_INSTALLER_NOLAUNCH:-0}"
FAILURES=()

step() { echo "  [$1/4] $2"; }
fail() { echo "  [X] $1"; FAILURES+=("$1"); }

banner() {
  echo "============================================================"
  echo "  GGeo Client — Installer (macOS)"
  echo "  All prerequisites are installed automatically from official sources."
  echo "  Log: $LOG"
  echo "============================================================"
  [ "$DRYRUN" = "1" ] && echo "  DRY-RUN MODE: no changes will be made."
  echo ""
}

# Resolve the newest python.org macOS pkg: first-party ftp listing, 3.13
# descending, probe for python-3.13.x-macos11.pkg; fall back to verified pin.
resolve_pkg_url() {
  local base="https://www.python.org/ftp/python"
  local v url
  for v in $(curl -fsSL "$base/" | grep -oE '3\.13\.[0-9]+' | sort -t. -k3 -nr | uniq | head -12); do
    url="$base/$v/python-$v-macos11.pkg"
    if curl -fsI "$url" >/dev/null 2>&1; then
      echo "$url"
      return 0
    fi
  done
  echo "$base/3.13.17/python-3.13.17-macos11.pkg"
}

py_ok() {
  local c v
  for c in python3.13 python3.12 python3.11 python3; do
    command -v "$c" >/dev/null 2>&1 || continue
    v=$("$c" -c 'import sys;print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo "0")
    case "$v" in 3.11|3.12|3.13) return 0 ;; esac
  done
  return 1
}

py_diag() {
  echo "      diagnostics:"
  echo "        python3.13 -> $(command -v python3.13 || echo '(not found)')"
  echo "        python3 --version  -> $(python3 --version 2>&1 || echo '(failed)')"
  echo "        /usr/local/bin     -> $(ls /usr/local/bin/python* 2>/dev/null | tr '\n' ' ')"
}

banner

# -- Step 1: Xcode CLT (git) ---------------------------------------------------
echo "[1/4] Xcode Command Line Tools (git)..."
if xcode-select -p >/dev/null 2>&1; then
  step 1 "Xcode CLT ......................... [OK] present"
else
  if [ "$DRYRUN" = "1" ]; then
    echo "  (dry-run) would run: xcode-select --install (Apple dialog)"
  else
    xcode-select --install >/dev/null 2>&1 || true
    echo ""
    echo "  The CLT installation dialog is showing — finish it,"
    echo "  then RUN THIS INSTALLER AGAIN."
    read -n 1 -s -r -p "  Press any key to exit..."
    exit 1
  fi
fi

# -- Step 2: Python 3.11–3.13 ---------------------------------------------------
if py_ok; then
  step 2 "Python 3.11–3.13 ................... [OK] $(python3 --version)"
else
  if [ "$DRYRUN" = "1" ]; then
    echo "  (dry-run) would download the official python.org pkg and run: sudo installer -pkg"
    echo "            selected URL: $(resolve_pkg_url)"
  else
    URL="$(resolve_pkg_url)"
    PKG="/tmp/$(basename "$URL")"
    echo "  downloading: $URL"
    curl -fSL "$URL" -o "$PKG" || { fail "Python download failed — check the connection, then run again"; }
    if [ ${#FAILURES[@]} -eq 0 ]; then
      echo "  installing $(basename "$PKG") (sudo password may be asked once)..."
      sudo installer -pkg "$PKG" -target / || { fail "Python pkg install failed — run again"; }
      hash -r
      if py_ok; then
        step 2 "Python 3.11–3.13 ................... [OK] $(python3 --version)"
      else
        py_diag
        fail "python3 still not found after a successful pkg install — see diagnostics above"
      fi
    fi
  fi
fi

# -- Step 3: GGeo Client ---------------------------------------------------------
DEST="$HOME/ggeo-client"
if [ "$DRYRUN" = "1" ]; then
  echo "  (dry-run) would clone/pull the repo to $DEST"
elif [ -d "$DEST/.git" ]; then
  git -C "$DEST" pull --ff-only || fail "git pull failed — check the connection"
  [ ${#FAILURES[@]} -eq 0 ] && step 3 "GGeo Client ......................... [OK] updated"
else
  git clone https://github.com/gproject2112/ggeo-client-dist "$DEST" || fail "git clone failed — check the connection"
  [ ${#FAILURES[@]} -eq 0 ] && step 3 "GGeo Client ......................... [OK] cloned"
fi

# -- Summary -------------------------------------------------------------------
echo ""
if [ ${#FAILURES[@]} -gt 0 ]; then
  echo "  Some steps FAILED:"
  for f in "${FAILURES[@]}"; do echo "   - $f"; done
  echo "  Fix the cause, then RUN THIS INSTALLER AGAIN —"
  echo "  completed steps are skipped automatically."
  read -n 1 -s -r -p "  Press any key to exit..."
  exit 1
fi

if [ "$DRYRUN" = "1" ]; then
  echo "  (dry-run) without GGEO_DRYRUN, the steps above run for real."
elif [ "$NOLAUNCH" != "1" ]; then
  echo "  Opening GGeo Client for first-time setup..."
  open "$DEST/GGeo.command"
fi
echo "  Done."
read -n 1 -s -r -p "  Press any key to exit..." || true
exit 0
