#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Adds .deb files to the apt repository on the gh-pages branch, regenerates
# and signs its indexes, and pushes the branch. Run by the deb workflow.
#
#   APT_SIGNING_KEY=<armored private key> packaging/apt/publish.sh DIR_WITH_DEBS
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEBS="$(cd "$1" && pwd)"
SUITE=noble
COMPONENT=main
ARCH=amd64
: "${APT_SIGNING_KEY:?the signing key is missing}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SITE="$WORK/site"
export GNUPGHOME="$WORK/gnupg"
install -d -m 0700 "$GNUPGHOME"
printf '%s\n' "$APT_SIGNING_KEY" | gpg --batch --quiet --import
KEY="$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr/{print $10; exit}')"

cd "$ROOT"
if git fetch -q origin gh-pages 2>/dev/null; then
  git worktree add -q "$SITE" FETCH_HEAD
  git -C "$SITE" switch -q -C gh-pages
else
  git worktree add -q --orphan -b gh-pages "$SITE"
fi

# ---- packages: a published file never changes
install -d "$SITE/pool/$COMPONENT"
added=0
for deb in "$DEBS"/*.deb; do
  dest="$SITE/pool/$COMPONENT/$(basename "$deb")"
  if [ -e "$dest" ]; then
    echo "already published: $(basename "$deb")"
  else
    cp "$deb" "$dest"; added=1
    echo "added: $(basename "$deb")"
  fi
done

# ---- indexes
cd "$SITE"
dist="dists/$SUITE"
rm -rf "$dist"
install -d "$dist/$COMPONENT/binary-$ARCH"
apt-ftparchive packages "pool/$COMPONENT" > "$dist/$COMPONENT/binary-$ARCH/Packages"
gzip -9nkf "$dist/$COMPONENT/binary-$ARCH/Packages"
apt-ftparchive \
  -o APT::FTPArchive::Release::Origin=nm-tailscale \
  -o APT::FTPArchive::Release::Label=nm-tailscale \
  -o APT::FTPArchive::Release::Suite="$SUITE" \
  -o APT::FTPArchive::Release::Codename="$SUITE" \
  -o APT::FTPArchive::Release::Architectures="$ARCH" \
  -o APT::FTPArchive::Release::Components="$COMPONENT" \
  -o APT::FTPArchive::Release::Description="Tailscale as a NetworkManager VPN connection, for KDE neon" \
  release "$dist" > "$WORK/Release"
mv "$WORK/Release" "$dist/Release"
gpg --batch --yes --local-user "$KEY" --clearsign -o "$dist/InRelease" "$dist/Release"
gpg --batch --yes --local-user "$KEY" --armor --detach-sign -o "$dist/Release.gpg" "$dist/Release"

cp "$ROOT/packaging/apt/nm-tailscale-archive-keyring.asc" .
gpg --dearmor < nm-tailscale-archive-keyring.asc > nm-tailscale-archive-keyring.gpg
cp "$ROOT/packaging/apt/nm-tailscale.sources" .
touch .nojekyll
cat > index.html <<'EOF'
<!DOCTYPE html>
<html lang="en"><meta charset="utf-8"><title>nm-tailscale apt repository</title>
<body style="font-family:sans-serif;max-width:46em;margin:2em auto;line-height:1.5">
<h1>nm-tailscale apt repository</h1>
<p>Packages of <a href="https://github.com/metallcorn/nm-tailscale">nm-tailscale</a> for KDE neon.
Installing the package from <a href="https://github.com/metallcorn/nm-tailscale/releases">Releases</a>
adds this repository, so updates then arrive through Discover. To add it by hand:</p>
<pre>
sudo install -d /etc/apt/keyrings
sudo curl -fsSL -o /etc/apt/keyrings/nm-tailscale-archive-keyring.gpg \
  https://metallcorn.github.io/nm-tailscale/nm-tailscale-archive-keyring.gpg
sudo curl -fsSL -o /etc/apt/sources.list.d/nm-tailscale.sources \
  https://metallcorn.github.io/nm-tailscale/nm-tailscale.sources
sudo apt update &amp;&amp; sudo apt install network-manager-tailscale
</pre>
</body></html>
EOF

git add -A
if git diff --cached --quiet; then
  echo "repository unchanged"
  exit 0
fi
git -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -q -m "apt repository: $( [ "$added" = 1 ] && echo "add $(cd "$DEBS" && ls *.deb | tr '\n' ' ')" || echo "refresh indexes")"
git push -q origin gh-pages
echo "published"
