#!/bin/sh -e

CHROOT=${CHROOT=$(pwd)/rootfs}
SRCDIR=$(pwd)/src

# install gt dependencies
chroot ${CHROOT} qemu-aarch64-static /bin/sh \
    -c " apt update; apt install libconfig-dev -y"

# 编译 C23 符号兼容层
aarch64-linux-gnu-gcc -c compat.c -o compat.o

mkdir -p build
cp compat.o build/compat.o

# build and install libusbgx
(
cd src/libusbgx/
autoreconf -i
)

mkdir -p build
(
cd build
PKG_CONFIG_PATH=${CHROOT}/usr/lib/aarch64-linux-gnu/pkgconfig \
    ${SRCDIR}/libusbgx/configure \
        --host aarch64-linux-gnu \
        --prefix=/usr \
        --with-sysroot=${CHROOT}
)

make -C build DESTDIR=$(pwd)/dist \
    CFLAGS="--sysroot=${CHROOT}" \
    LDFLAGS="-L${CHROOT}/usr/lib/aarch64-linux-gnu -L${CHROOT}/usr/lib -Wl,--wrap=__isoc23_strtol -Wl,--wrap=__isoc23_strtoll -Wl,--wrap=__isoc23_strtoul -Wl,--wrap=__isoc23_strtoull" \
    LIBS="../compat.o" \
    install

make -C build DESTDIR=$(pwd)/dist \
    CFLAGS="--sysroot=${CHROOT}" \
    LDFLAGS="-L${CHROOT}/usr/lib/aarch64-linux-gnu -L${CHROOT}/usr/lib -Wl,--wrap=__isoc23_strtol -Wl,--wrap=__isoc23_strtoll -Wl,--wrap=__isoc23_strtoul -Wl,--wrap=__isoc23_strtoull" \
    LIBS="../compat.o" \
    install

# 清空 build，准备 CMake 构建 gt
rm -rf build/*
mkdir -p build

PKG_CONFIG_PATH=${CHROOT}/usr/lib/pkgconfig:${CHROOT}/usr/lib/aarch64-linux-gnu/pkgconfig \
    cmake -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_CXX_COMPILER=aarch64-linux-gnu-g++ \
        -DCMAKE_C_COMPILER=aarch64-linux-gnu-gcc \
        -DCMAKE_C_FLAGS="-I$(pwd)/dist/usr/include" \
        -DCMAKE_EXE_LINKER_FLAGS="-L$(pwd)/dist/usr/lib -Wl,--wrap=__isoc23_strtol -Wl,--wrap=__isoc23_strtoll -Wl,--wrap=__isoc23_strtoul -Wl,--wrap=__isoc23_strtoull $(pwd)/compat.o" \
        -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
        -DCMAKE_SYSROOT=${CHROOT} \
        -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
        -S ${SRCDIR}/gt/source \
        -B build

make -C build DESTDIR=$(pwd)/dist install

rm -rf dist/usr/share dist/usr/lib/cmake dist/usr/lib/pkgconfig \
    dist/usr/lib/*a dist/usr/bin/ga* dist/usr/bin/s* dist/usr/include

cp -a configs/templates dist/etc/gt
