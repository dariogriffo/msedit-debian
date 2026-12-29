#!/bin/bash
# Compiles the msedit .deb for one suite and architecture from that suite's
# source package (see build_src.sh), in a container of that suite, so it
# loads (and depends on) the suite's own ICU.
#
# The build is native: amd64 on an amd64 host, arm64 on an arm64 host
# (GitHub's ubuntu-24.04-arm runner). Ubuntu packages get the _ubu suffix
# the mirror's download script expects.
#
# Usage: ./build_debian.sh <msedit_version> <build_version> <suite> [architecture]
set -euo pipefail

msedit_VERSION=${1:-}
BUILD_VERSION=${2:-}
SUITE=${3:-}
ARCH=${4:-amd64}
if [ -z "$msedit_VERSION" ] || [ -z "$BUILD_VERSION" ] || [ -z "$SUITE" ]; then
    echo "Usage: $0 <msedit_version> <build_version> <suite> [architecture]"
    echo "Example: $0 2.1.0 1 trixie amd64"
    exit 1
fi

case "$SUITE" in
    bookworm|trixie|forky|sid)               BASE_IMAGE="debian:${SUITE}"; SUFFIX="" ;;
    jammy|noble|questing|resolute|stonking)  BASE_IMAGE="ubuntu:${SUITE}"; SUFFIX="_ubu" ;;
    *) echo "❌ Unsupported suite: ${SUITE}"; exit 1 ;;
esac

case "$ARCH" in
    amd64|arm64) ;;
    *) echo "❌ Unsupported architecture: $ARCH (amd64, arm64)"; exit 1 ;;
esac
case "$(uname -m)" in
    x86_64) HOST_ARCH=amd64 ;;
    aarch64) HOST_ARCH=arm64 ;;
    *) HOST_ARCH=$(uname -m) ;;
esac
if [ "$ARCH" != "$HOST_ARCH" ]; then
    echo "❌ $ARCH is compiled natively and this host is $HOST_ARCH"
    exit 1
fi

FULL_VERSION="${msedit_VERSION}-${BUILD_VERSION}~${SUITE}"
DSC="msedit_${FULL_VERSION}.dsc"
for f in "$DSC" "msedit_${FULL_VERSION}.debian.tar.xz" "msedit_${msedit_VERSION}.orig.tar.gz"; do
    if [ ! -f "$f" ]; then
        echo "❌ $f not found; run ./build_src.sh ${msedit_VERSION} ${BUILD_VERSION} first"
        exit 1
    fi
done

echo "==> Building msedit ${FULL_VERSION} (${ARCH}) on ${BASE_IMAGE}"

CTX=$(mktemp -d)
trap 'rm -rf "$CTX"' EXIT
cp Dockerfile "$DSC" "msedit_${FULL_VERSION}.debian.tar.xz" "msedit_${msedit_VERSION}.orig.tar.gz" "$CTX/"

IMAGE="msedit-build-${SUITE}"
docker build -t "$IMAGE" --build-arg "BASE_IMAGE=${BASE_IMAGE}" --build-arg "DSC=${DSC}" "$CTX"

mkdir -p "$CTX/out"
cid=$(docker create "$IMAGE")
docker cp "${cid}:/out/." "$CTX/out/"
docker rm "$cid" > /dev/null

DEB="$CTX/out/msedit_${FULL_VERSION}_${ARCH}.deb"
if [ ! -f "$DEB" ]; then
    echo "❌ Expected $(basename "$DEB"), got:"; ls "$CTX/out"
    exit 1
fi
# edit must dlopen() the suite's versioned ICU (libicuuc.so.NN), not the
# unversioned name only libicu-dev provides, and the package must depend on
# the libicuNN that ships it.
mkdir "$CTX/x"
dpkg-deb -x "$DEB" "$CTX/x"
icu=$(grep -aoE 'libicuuc\.so\.[0-9]+' "$CTX/x/usr/bin/msedit" | sort -u)
if [ "$(echo "$icu" | wc -l)" -ne 1 ] || [ -z "$icu" ]; then
    echo "❌ usr/bin/msedit does not name one versioned libicuuc: '${icu}'"
    exit 1
fi
if ! grep -aq "libicui18n.so.${icu##*.}" "$CTX/x/usr/bin/msedit"; then
    echo "❌ usr/bin/msedit does not name libicui18n.so.${icu##*.}"
    exit 1
fi
if ! dpkg-deb -f "$DEB" Depends | grep -qE "(^|, )libicu${icu##*.}( |,|$)"; then
    echo "❌ Depends lacks libicu${icu##*.}: $(dpkg-deb -f "$DEB" Depends)"
    exit 1
fi
echo "  ICU: ${icu}, Depends: $(dpkg-deb -f "$DEB" Depends)"
cp "$DEB" "msedit_${FULL_VERSION}_${ARCH}${SUFFIX}.deb"
echo "  ✅ msedit_${FULL_VERSION}_${ARCH}${SUFFIX}.deb"
