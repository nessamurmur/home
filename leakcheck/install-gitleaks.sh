#!/usr/bin/env bash
# Install the pinned gitleaks binary and check its sha256.
set -euo pipefail

version=8.30.1
default_config_sha256=e163e53b9e7e8a8511e77271e2b323ed057759542a6d988258afe3a1fa329caf

# The default gitleaks config allowlists *.svg, lockfiles, and other paths for
# every rule, including the rules in this repo. Drop that path list and keep
# the rules. The file is pinned to the same release as the binary.
ensure_default_config() {
  local dest raw tmp got want
  dest="$HOME/.local/share/leakcheck/gitleaks-default.toml"
  if [[ -f "$dest" ]]; then
    return 0
  fi
  tmp=$(mktemp -d)
  raw="$tmp/gitleaks.toml"
  curl -fsSL -o "$raw" "https://raw.githubusercontent.com/gitleaks/gitleaks/v${version}/config/gitleaks.toml"
  if command -v sha256sum >/dev/null; then
    got=$(sha256sum "$raw" | awk '{ print $1 }')
  else
    got=$(shasum -a 256 "$raw" | awk '{ print $1 }')
  fi
  want=$default_config_sha256
  if [[ "$got" != "$want" ]]; then
    echo "leak check: default config checksum mismatch" >&2
    rm -rf "$tmp"
    return 1
  fi
  mkdir -p "$(dirname "$dest")"
  awk '
    /^\[allowlist\]$/ { in_al = 1; print; next }
    /^\[/ { in_al = 0 }
    in_al && /^paths = \[/ { skip = 1; next }
    skip && /^\]$/ { skip = 0; next }
    skip { next }
    { print }
  ' "$raw" >"$dest"
  rm -rf "$tmp"
}

# Checksum lines are a 64-character hex string and an asset name. The match
# uses length, so an awk that treats brace repeats as literal text still finds the pin.
checksum_of() {
  local asset=$1 pin=$2
  awk -v file="$asset" '
    function hex64(s,    i, c) {
      if (length(s) != 64) return 0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c !~ /[0-9a-f]/) return 0
      }
      return 1
    }
    hex64($1) && $2 == file { print $1; exit }
  ' "$pin"
}

install_main() {
  local root pin dest link os arch asset want url got
  # tmp is not local: the EXIT trap runs after install_main returns.
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  ensure_default_config
  pin="$root/gitleaks.sha256"
  dest="$HOME/.local/share/leakcheck/gitleaks-$version"
  link="$HOME/.local/share/leakcheck/gitleaks"

  os=$(uname -s)
  arch=$(uname -m)
  case "$os-$arch" in
    Linux-x86_64) asset="gitleaks_${version}_linux_x64.tar.gz" ;;
    Linux-aarch64 | Linux-arm64) asset="gitleaks_${version}_linux_arm64.tar.gz" ;;
    Darwin-x86_64) asset="gitleaks_${version}_darwin_x64.tar.gz" ;;
    Darwin-arm64) asset="gitleaks_${version}_darwin_arm64.tar.gz" ;;
    *)
      echo "leak check: no pinned gitleaks build for $os $arch" >&2
      exit 1
      ;;
  esac

  if [[ -x "$dest/gitleaks" ]] && [[ "$("$dest/gitleaks" version 2>/dev/null || true)" == "$version" ]]; then
    ln -sfn "$dest/gitleaks" "$link"
    echo "ok      gitleaks"
    exit 0
  fi

  want=$(checksum_of "$asset" "$pin")
  if [[ -z "$want" ]]; then
    echo "leak check: $asset is not in $pin" >&2
    exit 1
  fi

  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  url="https://github.com/gitleaks/gitleaks/releases/download/v${version}/${asset}"
  curl -fsSL -o "$tmp/$asset" "$url"
  if command -v sha256sum >/dev/null; then
    got=$(sha256sum "$tmp/$asset" | awk '{ print $1 }')
  else
    got=$(shasum -a 256 "$tmp/$asset" | awk '{ print $1 }')
  fi
  if [[ "$got" != "$want" ]]; then
    echo "leak check: checksum mismatch for $asset" >&2
    echo "leak check: want $want" >&2
    echo "leak check: got  $got" >&2
    exit 1
  fi

  mkdir -p "$dest"
  tar -xzf "$tmp/$asset" -C "$dest" gitleaks
  chmod +x "$dest/gitleaks"
  if [[ "$("$dest/gitleaks" version)" != "$version" ]]; then
    echo "leak check: installed binary is not $version" >&2
    exit 1
  fi
  ln -sfn "$dest/gitleaks" "$link"
  echo "installed gitleaks"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  install_main
fi
