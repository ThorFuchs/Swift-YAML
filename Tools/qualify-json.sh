#!/bin/sh
set -eu
version=${1:?Pass a qualified Swift-JSON version: 2.0.0 or 2.0.1}
case "$version" in
  2.0.0) revision=f11b2b66220fe6d689fd2a592c9b749c7cc6a8f1 ;;
  2.0.1) revision=031e89e22d368a8b9ef42e62fab01067c26e7c7e ;;
  *) echo "Unsupported qualification version: $version" >&2; exit 1 ;;
esac
swift package resolve
swift package resolve swift-json --version "$version"
grep -F "\"version\" : \"$version\"" Package.resolved
grep -F "\"revision\" : \"$revision\"" Package.resolved
test "$(git -C .build/checkouts/Swift-JSON rev-parse HEAD)" = "$revision"
swift test --force-resolved-versions
swift test -c release --force-resolved-versions
