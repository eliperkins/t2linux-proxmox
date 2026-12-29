#!/bin/bash
# Verify a kernel release and test it on a T2 Mac running Proxmox VE.
# Runs on a workstation with gh logged in, so the server needs no GitHub access.
#
#   ./install-kernel.sh install root@host [tag]   verify, install, use for the next start only
#   ./install-kernel.sh promote root@host         after a good start: make it the default
#
# Extra ssh options go in SSH_OPTS, for example SSH_OPTS="-i ~/.ssh/key".
set -euo pipefail

REPO=${REPO:-eliperkins/t2linux-proxmox}
SSH_ARGS=()
[ -z "${SSH_OPTS:-}" ] || read -ra SSH_ARGS <<< "${SSH_OPTS//\~/$HOME}"

die() {
	echo "Stopped: $*" >&2
	exit 1
}

remote() {
	ssh ${SSH_ARGS[@]+"${SSH_ARGS[@]}"} "$HOST" "$@"
}

check_tag() {
	[[ $1 =~ ^v([0-9]+\.[0-9]+\.[0-9]+-[0-9]+-pve-t2)\.([0-9]+)$ ]] || die "unexpected tag '$1'"
	KVNAME=${BASH_REMATCH[1]}
}

verify() {
	local dir=$1 commit deb
	(cd "$dir" && shasum -a 256 --check --strict SHA256SUMS) || die "checksum mismatch"
	commit=$(gh api "repos/$REPO/commits/$TAG" --jq .sha)
	for deb in "$dir"/*.deb; do
		# Signed by build.yml, on main, at the tagged commit, on a GitHub-hosted runner
		gh attestation verify "$deb" --repo "$REPO" \
			--signer-workflow "$REPO/.github/workflows/build.yml" \
			--source-ref refs/heads/main --source-digest "$commit" \
			--deny-self-hosted-runners >/dev/null || die "no valid signature for ${deb##*/}"
		echo "Signature OK: ${deb##*/} (commit ${commit:0:12})"
	done
}

install_kernel() {
	TAG=${1:-$(gh release list -R "$REPO" --limit 1 --json tagName --jq '.[0].tagName')}
	check_tag "$TAG"
	TMP=$(mktemp -d)
	trap 'rm -rf "$TMP"' EXIT
	echo "Downloading $TAG"
	gh release download "$TAG" -R "$REPO" -D "$TMP" \
		-p "proxmox-kernel-${KVNAME}_*.deb" -p "proxmox-headers-${KVNAME}_*.deb" -p SHA256SUMS
	[ "$(find "$TMP" -name '*.deb' | wc -l | tr -d ' ')" = 2 ] || die "expected two packages"
	verify "$TMP"

	local rdir
	rdir=$(remote mktemp -d /var/tmp/t2-kernel.XXXXXX)
	[[ $rdir =~ ^/var/tmp/t2-kernel\.[A-Za-z0-9]+$ ]] || die "unexpected remote folder"
	scp -q ${SSH_ARGS[@]+"${SSH_ARGS[@]}"} "$TMP"/*.deb "$TMP/SHA256SUMS" "$HOST:$rdir/"
	remote bash -s -- "$rdir" "$KVNAME" <<'REMOTE'
set -euo pipefail
dir=$1 kvname=$2
trap 'rm -rf "$dir"' EXIT
cd "$dir"
sha256sum --check --strict SHA256SUMS
chmod 755 "$dir"
DEBIAN_FRONTEND=noninteractive apt-get install -y ./*.deb </dev/null
proxmox-boot-tool kernel pin "$kvname" --next-boot </dev/null
REMOTE
	echo
	echo "$KVNAME will be used for the next start only."
	echo "If it hangs, pick another kernel under Advanced options in the boot menu."
	echo "Restart, check it, then run: $0 promote $HOST"
}

promote() {
	local running tag
	running=$(remote uname -r)
	[[ $running =~ ^[0-9.]+-[0-9]+-pve-t2$ ]] || die "$HOST is running '$running', not a T2 kernel"
	tag=$(gh release list -R "$REPO" --limit 50 --json tagName --jq '.[].tagName' | grep -F "v$running." | head -1) ||
		die "no release for $running in $REPO"
	remote proxmox-boot-tool kernel pin "$running"
	gh release edit "$tag" -R "$REPO" --prerelease=false --latest
	echo "$running is now the default on $HOST, and $tag is marked stable."
}

[ $# -ge 2 ] || die "usage: $0 install|promote root@host [tag]"
HOST=$2
[[ $HOST != -* ]] || die "bad host"
case $1 in
install) install_kernel "${3:-}" ;;
promote) promote ;;
*) die "unknown command '$1'" ;;
esac
