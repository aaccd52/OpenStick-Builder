#!/bin/sh -e

CHROOT=${CHROOT=$(pwd)/rootfs}
RELEASE=${RELEASE=trixie}
HOST_NAME=${HOST_NAME=openstick-debian}

# 如果上次失败留下挂载，先尝试卸载
for a in dev/pts dev run sys proc; do
    umount "${CHROOT}/${a}" 2>/dev/null || true
done

rm -rf "${CHROOT}"

debootstrap --foreign --arch arm64 \
    --keyring /usr/share/keyrings/debian-archive-keyring.gpg ${RELEASE} "${CHROOT}"

# 探测当前系统的 qemu-aarch64 静态二进制
QEMU_SRC=""
BINFMT_INTERP=""

if [ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
    BINFMT_INTERP=$(awk '/^interpreter / {print $2}' /proc/sys/fs/binfmt_misc/qemu-aarch64)
fi

if [ -n "${BINFMT_INTERP}" ] && [ -x "${BINFMT_INTERP}" ]; then
    QEMU_SRC="${BINFMT_INTERP}"
elif [ -x /usr/bin/qemu-aarch64-static ]; then
    QEMU_SRC=/usr/bin/qemu-aarch64-static
elif [ -x /usr/libexec/qemu-binfmt/aarch64-binfmt-P ]; then
    QEMU_SRC=/usr/libexec/qemu-binfmt/aarch64-binfmt-P
elif [ -x /usr/bin/qemu-aarch64 ]; then
    QEMU_SRC=/usr/bin/qemu-aarch64
else
    echo "Error: qemu-aarch64 static binary not found" >&2
    exit 1
fi

echo "Using QEMU: ${QEMU_SRC}"

install -D -m 0755 "${QEMU_SRC}" "${CHROOT}/usr/bin/qemu-aarch64-static"

# 如果当前 binfmt 注册的解释器不是 /usr/bin/qemu-aarch64-static，
# 也在 chroot 内复制一份，避免 chroot 内执行子进程时找不到解释器
if [ -n "${BINFMT_INTERP}" ]; then
    case "${BINFMT_INTERP}" in
        /usr/bin/qemu-aarch64-static)
            ;;
        *)
            mkdir -p "${CHROOT}$(dirname "${BINFMT_INTERP}")"
            install -D -m 0755 "${BINFMT_INTERP}" "${CHROOT}${BINFMT_INTERP}"
            ;;
    esac
fi

mkdir -p "${CHROOT}/proc" "${CHROOT}/sys" "${CHROOT}/dev" "${CHROOT}/dev/pts" "${CHROOT}/run"

cleanup() {
    set +e
    umount "${CHROOT}/dev/pts" 2>/dev/null || true
    umount "${CHROOT}/dev" 2>/dev/null || true
    umount "${CHROOT}/run" 2>/dev/null || true
    umount "${CHROOT}/sys" 2>/dev/null || true
    umount "${CHROOT}/proc" 2>/dev/null || true
}

trap cleanup EXIT INT TERM

mount -t proc proc "${CHROOT}/proc"
mount -t sysfs sys "${CHROOT}/sys"
mount -o bind /dev "${CHROOT}/dev"
mount -o bind /dev/pts "${CHROOT}/dev/pts"
mount -o bind /run "${CHROOT}/run"

chroot "${CHROOT}" /usr/bin/qemu-aarch64-static /bin/bash /debootstrap/debootstrap --second-stage

cat << EOF > "${CHROOT}/etc/apt/sources.list"
deb http://deb.debian.org/debian ${RELEASE} main contrib non-free non-free-firmware
deb http://deb.debian.org/debian-security/ ${RELEASE}-security main contrib non-free non-free-firmware
deb http://deb.debian.org/debian ${RELEASE}-updates main contrib non-free non-free-firmware
EOF

cp scripts/setup.sh "${CHROOT}/setup.sh"
chroot "${CHROOT}" /usr/bin/qemu-aarch64-static /bin/sh -c /setup.sh

# cleanup
cleanup
trap - EXIT INT TERM

rm -f "${CHROOT}/setup.sh"
echo -n > "${CHROOT}/root/.bash_history"

echo "${HOST_NAME}" > "${CHROOT}/etc/hostname"
sed -i "/localhost/ s/$/ ${HOST_NAME}/" "${CHROOT}/etc/hosts"

# setup systemd services
mkdir -p "${CHROOT}/etc/systemd/system"
cp -a configs/system/* "${CHROOT}/etc/systemd/system"

cp -a scripts/msm-firmware-loader.sh "${CHROOT}/usr/sbin/"
chmod +x "${CHROOT}/usr/sbin/msm-firmware-loader.sh"

# setup NetworkManager
mkdir -p "${CHROOT}/etc/NetworkManager/system-connections"
cp configs/*.nmconnection "${CHROOT}/etc/NetworkManager/system-connections/"
chmod 0600 "${CHROOT}/etc/NetworkManager/system-connections/"*
sed -i '/\[main\]/a dns=dnsmasq' "${CHROOT}/etc/NetworkManager/NetworkManager.conf"

# enable autoconnect for usb0
cat << EOF > "${CHROOT}/etc/udev/rules.d/99-nm-usb0.rules"
SUBSYSTEM=="net", ACTION=="add|change|move", ENV{DEVTYPE}=="gadget", ENV{NM_UNMANAGED}="0"
EOF

# install kernel
KERNEL_URL=${KERNEL_URL=https://mirror.postmarketos.org/postmarketos/main/aarch64/linux-postmarketos-qcom-msm8916-6.12.1-r7.apk}
wget -qO /tmp/linux-msm8916.apk "${KERNEL_URL}"
tar xkzf /tmp/linux-msm8916.apk -C "${CHROOT}" --exclude=.PKGINFO --exclude=.SIGN*
rm -f /tmp/linux-msm8916.apk

mkdir -p "${CHROOT}/boot/extlinux"
cp configs/extlinux.conf "${CHROOT}/boot/extlinux/"

# copy custom dtb's
mkdir -p "${CHROOT}/boot/dtbs/qcom"
cp dtbs/* "${CHROOT}/boot/dtbs/qcom/"

# create missing directory
mkdir -p "${CHROOT}/lib/firmware/msm-firmware-loader"

# update fstab
echo "PARTUUID=80780b1d-0fe1-27d3-23e4-9244e62f8c46	/boot	ext2	defaults	0 2" > "${CHROOT}/etc/fstab"

# backup rootfs
tar cpzf rootfs.tgz --exclude="usr/bin/qemu-aarch64-static" -C rootfs .
