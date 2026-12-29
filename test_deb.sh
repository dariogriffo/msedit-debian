#!/bin/bash
# Installs a built msedit .deb in a clean container of its suite (native
# architecture), with only the runtime ICU it depends on (no libicu-dev),
# then runs it in tmux and searches a file: the find bar only opens when
# edit could load ICU, and LD_DEBUG must show it loading the versioned
# libicuuc.so.NN.
#
# Usage: ./test_deb.sh <deb> <suite>
set -euo pipefail

DEB=${1:-}
SUITE=${2:-}
if [ -z "$DEB" ] || [ -z "$SUITE" ] || [ ! -f "$DEB" ]; then
    echo "Usage: $0 <deb> <suite>"
    exit 1
fi
case "$SUITE" in
    bookworm|trixie|forky|sid)               IMAGE="debian:${SUITE}" ;;
    jammy|noble|questing|resolute|stonking)  IMAGE="ubuntu:${SUITE}" ;;
    *) echo "❌ Unsupported suite: ${SUITE}"; exit 1 ;;
esac

docker run --rm -i -v "$(realpath "$DEB"):/tmp/$(basename "$DEB"):ro" "$IMAGE" \
    bash -s "/tmp/$(basename "$DEB")" << 'EOS'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
DEB=$1
apt-get update -qq
apt-get install -y -qq "$DEB" > /dev/null
apt-get install -y -qq --no-install-recommends tmux > /dev/null
echo "  installed: $(dpkg-query -W -f='${Version}' msedit), Depends: $(dpkg-query -W -f='${Depends}' msedit)"
if dpkg-query -W -f='${Status}' libicu-dev 2>/dev/null | grep -q 'ok installed'; then
    echo "❌ libicu-dev is installed; the test needs the runtime ICU only"
    exit 1
fi
if [ -e /usr/bin/edit ] && dpkg-query -S /usr/bin/edit | grep -q '^msedit:'; then
    echo "❌ msedit ships /usr/bin/edit"
    exit 1
fi
msedit --version
# Ubuntu's minimal images drop man pages at unpack (dpkg path-exclude):
# look for it in the package instead.
dpkg-deb -c "$DEB" | grep -q '/usr/share/man/man1/msedit.1.gz$'
grep -q '^Exec=msedit %F$' /usr/share/applications/com.microsoft.edit.desktop
test -f /usr/share/icons/hicolor/scalable/apps/msedit.svg

printf 'first line\nhello world\n' > /tmp/sample.txt
export TERM=xterm-256color LANG=C.UTF-8
tmux new-session -d -x 100 -y 30 "LD_DEBUG=libs LD_DEBUG_OUTPUT=/tmp/ld msedit /tmp/sample.txt"
sleep 2
tmux send-keys C-f
sleep 1
tmux send-keys world
sleep 1
tmux send-keys Enter
sleep 1
screen=$(tmux capture-pane -p)
tmux kill-server || true
loaded=$(grep -ahoE 'calling init: [^ ]*libicu(uc|i18n)\.so[.0-9]*' /tmp/ld.* | sort -u || true)
echo "$loaded" | sed 's/^/  /'
if ! echo "$loaded" | grep -qE 'libicuuc\.so\.[0-9]+$' || ! echo "$loaded" | grep -qE 'libicui18n\.so\.[0-9]+$'; then
    echo "❌ msedit did not load the versioned ICU libraries"
    echo "$screen"
    exit 1
fi
if ! echo "$screen" | grep -q 'Find: world' || echo "$screen" | grep -q 'requires the ICU'; then
    echo "❌ The find bar did not open"
    echo "$screen"
    exit 1
fi
echo "$screen" | grep -E 'Find: world' | sed 's/^/  | /'
EOS
echo "  ✅ $(basename "$DEB") installs, loads ICU and searches on ${SUITE}"
