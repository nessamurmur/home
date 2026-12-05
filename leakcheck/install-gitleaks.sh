#!/usr/bin/env bash
# Install the pinned gitleaks binary and check its sha256.
set -euo pipefail

version=8.30.1
root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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

want=$(awk -v file="$asset" '$1 ~ /^[0-9a-f]{64}$/ && $2 == file { print $1 }' "$pin")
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
