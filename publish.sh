#!/bin/sh
# publish.sh <version> <rootfs.erofs> <kernelcache.efi> [channel]
# Regenerate + sign the update manifest for a release, then commit it. Artifacts go to the
# matching GitHub Release through the artifact proxy; this only publishes the signed pointer.
# The ROOT key is never used here -- only the signing key.
set -eu

ATOMLOOPS="${ATOMLOOPS:-$HOME/Projects/personal/AtomLoops}"
SIGNING_KEY="${SIGNING_KEY:-$ATOMLOOPS/signing-v1.key}"
SIGNING_CERT="${SIGNING_CERT:-$ATOMLOOPS/signing-cert-v1.json}"

# ATOM_SIGN names a built atom-sign; a release made before AtomLoops moved to
# Foundation runs the one in its checkout.
atom_sign() {
    if [ -n "${ATOM_SIGN:-}" ]; then
        "$ATOM_SIGN" "$@"
    else
        ( cd "$ATOMLOOPS" && go run ./cmd/atom-sign "$@" )
    fi
}

version="${1:?usage: publish.sh <version> <rootfs.erofs> <kernelcache.efi> [channel]}"
rootfs="${2:?rootfs artifact required}"
kc="${3:?kernelcache artifact required}"
arch="${ARCH:-x86_64}"
case "$arch" in
    x86_64) channel="${4:-stable}" ;;
    aarch64) channel="${4:-stable/aarch64}" ;;
    *) echo "publish.sh: unknown ARCH $arch" >&2; exit 1 ;;
esac
product_name="${PRODUCT_NAME:-Sinty OS Event Horizon}"
product_version="${PRODUCT_VERSION:?set PRODUCT_VERSION to the public release number}"
product_build="${PRODUCT_BUILD:?set PRODUCT_BUILD to the public build identifier}"
firmware_dir="${FIRMWARE_DIR:-$(dirname "$rootfs")}"
amd_firmware="${AMD_FIRMWARE_IMG:-$firmware_dir/firmware-active-amd.img}"
amd_firmware_hash="${AMD_FIRMWARE_HASHTREE:-$firmware_dir/firmware-active-amd.hash}"
amd_firmware_verity="${AMD_FIRMWARE_VERITY_HASH:?set AMD_FIRMWARE_VERITY_HASH}"
nvidia_firmware="${NVIDIA_FIRMWARE_IMG:-$firmware_dir/firmware-active-nvidia.img}"
nvidia_firmware_hash="${NVIDIA_FIRMWARE_HASHTREE:-$firmware_dir/firmware-active-nvidia.hash}"
nvidia_firmware_verity="${NVIDIA_FIRMWARE_VERITY_HASH:?set NVIDIA_FIRMWARE_VERITY_HASH}"
amd_firmware_version="${AMD_FIRMWARE_VERSION:-1}"
nvidia_firmware_version="${NVIDIA_FIRMWARE_VERSION:-1}"
amd_firmware_extra="${AMD_FIRMWARE_EXTRA:-}"
nvidia_firmware_extra="${NVIDIA_FIRMWARE_EXTRA:-}"
# The hash tree and the loader signature are part of the release, not extras: without
# them a device stages an update it can never boot. Conventional names beside the
# artifacts, overridable for odd layouts.
rootfs_ht="${ROOTFS_HASHTREE:-${rootfs%.erofs}.hash}"
kc_sig="${KC_SIG:-$kc.sig}"
# dm-verity ROOT hash of the image, the value baked in its UKI cmdline. The device
# compares it against the running cmdline before promoting, so without it the update
# stages, boots, and stays pending forever. veritysetup printed it at build time.
verity="${ROOTFS_VERITY_HASH:-}"
if [ -z "$verity" ] && [ -f "$(dirname "$rootfs")/verity-output.txt" ]; then
    verity=$(awk '/Root hash:/{print $3}' "$(dirname "$rootfs")/verity-output.txt")
fi
[ -n "$verity" ] || { echo "publish: set ROOTFS_VERITY_HASH (or provide verity-output.txt beside $rootfs)" >&2; exit 1; }
[ -f "$rootfs_ht" ] || { echo "publish: missing rootfs hash tree $rootfs_ht" >&2; exit 1; }
[ -f "$kc_sig" ] || { echo "publish: missing kernelcache signature $kc_sig" >&2; exit 1; }
[ -f "$amd_firmware" ] || { echo "publish: missing AMD firmware image $amd_firmware" >&2; exit 1; }
[ -f "$amd_firmware_hash" ] || { echo "publish: missing AMD firmware hash tree $amd_firmware_hash" >&2; exit 1; }
[ -f "$nvidia_firmware" ] || { echo "publish: missing NVIDIA firmware image $nvidia_firmware" >&2; exit 1; }
[ -f "$nvidia_firmware_hash" ] || { echo "publish: missing NVIDIA firmware hash tree $nvidia_firmware_hash" >&2; exit 1; }
min="${MIN_VERSION:-$version}"
loader="${LOADER_IMG:-}"
loader_sig="${LOADER_SIG:-$loader.sig}"
if [ -n "$loader" ]; then
    [ -f "$loader" ] || { echo "publish: missing boot loader $loader" >&2; exit 1; }
    [ -f "$loader_sig" ] || { echo "publish: missing boot loader signature $loader_sig" >&2; exit 1; }
fi
recovery="${RECOVERY_IMG:-}"
recovery_sig="${RECOVERY_SIG:-$recovery.sig}"
if [ -n "$recovery" ]; then
    [ -f "$recovery" ] || { echo "publish: missing recovery image $recovery" >&2; exit 1; }
    [ -f "$recovery_sig" ] || { echo "publish: missing recovery signature $recovery_sig" >&2; exit 1; }
    [ -n "${RECOVERY_VERSION:-}" ] || { echo "publish: RECOVERY_VERSION required with RECOVERY_IMG" >&2; exit 1; }
fi

here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$here/$channel"
base="${ARTIFACT_BASE:-https://updates.sinty.dev/artifacts}/$version"
release="$version"
if [ "$arch" != x86_64 ]; then
    base="$base/$arch"
    release="$version-$arch"
fi

set --
if [ -n "$loader" ]; then
    loader_base="${LOADER_BASE:-$base}"
    set -- --loader "$loader" --loader-url "$loader_base/$(basename "$loader")" \
        --loader-sig "$loader_sig" --loader-sig-url "$loader_base/$(basename "$loader_sig")"
fi
if [ -n "$recovery" ]; then
    recovery_base="${RECOVERY_BASE:-https://github.com/singularityos-lab/sinty-updates/releases/download/$release}"
    set -- "$@" --recovery "$recovery" --recovery-url "$recovery_base/$(basename "$recovery")" \
        --recovery-sig "$recovery_sig" --recovery-sig-url "$recovery_base/$(basename "$recovery_sig")" \
        --recovery-version "$RECOVERY_VERSION"
fi
families=""
for fkc in "$(dirname "$kc")"/kernelcache.*.efi; do
    [ -f "$fkc" ] || continue
    name="${fkc##*/kernelcache.}"
    name="${name%.efi}"
    case "$name" in *.*|"") continue ;; esac
    [ -f "$fkc.sig" ] || { echo "publish: missing signature for $fkc" >&2; exit 1; }
    set -- "$@" --kernel-family "name=$name,kc=$fkc,url=$base/$(basename "$fkc"),sig=$fkc.sig,sig-url=$base/$(basename "$fkc").sig"
    families="$families $fkc $fkc.sig"
done
if [ -n "${KERNEL_RELEASE:-}" ]; then
    set -- "$@" --kernel-release "$KERNEL_RELEASE"
fi
if [ -n "${APPLY_CLASS:-}" ]; then
    set -- "$@" --apply-class "$APPLY_CLASS" --live-from "${LIVE_FROM:?set LIVE_FROM with APPLY_CLASS}"
fi
atom_sign manifest "$@" \
    --version "$version" --min-version "$min" --arch "$arch" \
    --product-name "$product_name" --product-version "$product_version" \
    --product-build "$product_build" \
    --rootfs "$rootfs" --rootfs-url "$base/$(basename "$rootfs")" \
    --rootfs-verity-hash "$verity" \
    --rootfs-hashtree "$rootfs_ht" --rootfs-hashtree-url "$base/$(basename "$rootfs_ht")" \
    --kernelcache "$kc" --kc-url "$base/$(basename "$kc")" \
    --kc-sig "$kc_sig" --kc-sig-url "$base/$(basename "$kc_sig")" \
    --bundle "name=amd,img=$amd_firmware,url=$base/$(basename "$amd_firmware"),verity=$amd_firmware_verity,hashtree=$amd_firmware_hash,hashtree-url=$base/$(basename "$amd_firmware_hash"),version=$amd_firmware_version,chips=amd$amd_firmware_extra" \
    --bundle "name=nvidia,img=$nvidia_firmware,url=$base/$(basename "$nvidia_firmware"),verity=$nvidia_firmware_verity,hashtree=$nvidia_firmware_hash,hashtree-url=$base/$(basename "$nvidia_firmware_hash"),version=$nvidia_firmware_version,chips=nvidia$nvidia_firmware_extra" \
    --out "$here/$channel/manifest.json"
# MANIFEST_EXTENSIONS names a JSON object stored as "extensions" before signing: the
# updater ignores it, components that trust the verified manifest read their part.
if [ -n "${MANIFEST_EXTENSIONS:-}" ]; then
    jq --slurpfile ext "$MANIFEST_EXTENSIONS" '.extensions = $ext[0]' \
        "$here/$channel/manifest.json" > "$here/$channel/manifest.json.new"
    mv "$here/$channel/manifest.json.new" "$here/$channel/manifest.json"
fi
atom_sign sign --manifest "$here/$channel/manifest.json" --priv "$SIGNING_KEY"

# keep the (root-signed) signing cert alongside the manifest
cp "$SIGNING_CERT"     "$here/$channel/signing-cert.json"
cp "$SIGNING_CERT.sig" "$here/$channel/signing-cert.json.sig"

echo "published $channel/$version -- upload $rootfs $rootfs_ht $kc $kc_sig $amd_firmware $amd_firmware_hash $nvidia_firmware $nvidia_firmware_hash$families${loader:+ $loader $loader_sig}${recovery:+ $recovery $recovery_sig} to the '$release' GitHub Release, then commit+push"
