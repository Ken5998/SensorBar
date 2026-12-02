#!/usr/bin/env bash
# Publishes the GitHub release for TAG with the dmg, zip and checksums in a folder
# (default dist/). Used by the release workflow, from the repository root.
#
#   TAG=v0.2.0 VERSION=0.2.0 TARGET_SHA=<commit> GH_TOKEN=… GITHUB_REPOSITORY=owner/repo \
#     ./scripts/publish-release.sh dist
set -euo pipefail

DIR="${1:-dist}"
: "${TAG:?}" "${VERSION:?}" "${TARGET_SHA:?}" "${GITHUB_REPOSITORY:?}"

files=("SensorBar-$VERSION.dmg" "SensorBar-$VERSION.zip" "SHA256SUMS.txt")
for file in "${files[@]}"; do
  if [ ! -f "$DIR/$file" ]; then
    echo "Missing $DIR/$file" >&2
    ls -l "$DIR" >&2 || true
    exit 1
  fi
done

echo "==> Verifying checksums"
if command -v sha256sum > /dev/null; then
  (cd "$DIR" && sha256sum -c SHA256SUMS.txt)
else
  (cd "$DIR" && shasum -a 256 -c SHA256SUMS.txt)
fi

echo "==> Publishing $TAG"
gh release create "$TAG" \
  "${files[@]/#/$DIR/}" \
  --repo "$GITHUB_REPOSITORY" \
  --target "$TARGET_SHA" \
  --title "SensorBar $VERSION" \
  --notes-file "docs/releases/$TAG.md"
