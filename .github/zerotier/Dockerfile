# syntax=docker/dockerfile:1
FROM ubuntu:26.04 AS base
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*

FROM base AS build
ARG LLVM_MAJOR
ARG ZEROTIER_VERSION
ARG MIMALLOC_VERSION
ARG BUILD_JOBS
ARG CFLAGS
ARG CXXFLAGS
ARG LDFLAGS

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
         cargo cmake curl gcc git libc6-dev libssl-dev make pkgconf \
    && curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key \
         -o /usr/share/keyrings/apt.llvm.org.asc \
    && printf 'deb [signed-by=/usr/share/keyrings/apt.llvm.org.asc] https://apt.llvm.org/resolute/ llvm-toolchain-resolute-%s main\n' \
         "$LLVM_MAJOR" > /etc/apt/sources.list.d/llvm.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends -t "llvm-toolchain-resolute-$LLVM_MAJOR" \
         "clang-$LLVM_MAJOR" "lld-$LLVM_MAJOR" "libclang-rt-$LLVM_MAJOR-dev" \
         "libc++-$LLVM_MAJOR-dev" "libc++abi-$LLVM_MAJOR-dev" "libunwind-$LLVM_MAJOR-dev" \
    && rm -rf /var/lib/apt/lists/*

ENV PATH="/usr/lib/llvm-${LLVM_MAJOR}/bin:${PATH}" \
    CC=clang CXX=clang++

WORKDIR /src
RUN git clone --depth 1 --branch "$ZEROTIER_VERSION" https://github.com/zerotier/ZeroTierOne.git zerotier \
    && git clone --depth 1 --branch "v$MIMALLOC_VERSION" https://github.com/microsoft/mimalloc.git mimalloc

# Keep the requested CPU tuning and preserve Prometheus's NaN and infinity handling.
RUN clang --version \
    && sed -i 's/ -march=armv8-a+crypto -mtune=generic -mstrict-align/ -mstrict-align/g' zerotier/make-linux.mk \
    && sed -i 's/^#include <math.h>$/#include <cmath>/' \
         zerotier/ext/prometheus-cpp-lite-1.0/core/include/prometheus/text_serializer.h \
    && CXXFLAGS="$CXXFLAGS -fno-finite-math-only" CARGO_BUILD_JOBS="$BUILD_JOBS" \
         make -C zerotier -j"$BUILD_JOBS" ZT_CARGO_FLAGS='--release --locked' one \
    && install -Dm755 zerotier/zerotier-one /out/usr/sbin/zerotier-one \
    && ln -s zerotier-one /out/usr/sbin/zerotier-cli \
    && ln -s zerotier-one /out/usr/sbin/zerotier-idtool \
    && install -Dm644 zerotier/LICENSE-MPL.txt /out/usr/share/doc/zerotier-one/LICENSE-MPL.txt \
    && printf 'ZeroTier One source: https://github.com/zerotier/ZeroTierOne/tree/%s\n' \
         "$ZEROTIER_VERSION" > /out/usr/share/doc/zerotier-one/SOURCE

RUN cmake -S mimalloc -B mimalloc/build \
         -DCMAKE_BUILD_TYPE=Release \
         -DCMAKE_INSTALL_PREFIX=/opt/mimalloc \
         -DCMAKE_INSTALL_LIBDIR=lib \
         -DMI_BUILD_SHARED=ON \
         -DMI_BUILD_STATIC=OFF \
         -DMI_BUILD_OBJECT=OFF \
         -DMI_BUILD_TESTS=OFF \
         -DMI_OVERRIDE=ON \
         -DMI_OPT_ARCH=OFF \
    && cmake --build mimalloc/build --parallel "$BUILD_JOBS" \
    && cmake --install mimalloc/build \
    && install -d /out/opt/mimalloc/lib \
    && cp -a /opt/mimalloc/lib/libmimalloc.so* /out/opt/mimalloc/lib/ \
    && install -Dm644 mimalloc/LICENSE /out/usr/share/doc/mimalloc/LICENSE

FROM base AS runtime
ARG LLVM_MAJOR
RUN --mount=type=bind,from=build,source=/usr/share/keyrings/apt.llvm.org.asc,target=/usr/share/keyrings/apt.llvm.org.asc \
    --mount=type=bind,from=build,source=/etc/apt/sources.list.d/llvm.list,target=/etc/apt/sources.list.d/llvm.list \
    apt-get update \
    && apt-get install -y --no-install-recommends -t "llvm-toolchain-resolute-$LLVM_MAJOR" \
         "libc++1-$LLVM_MAJOR" "libc++abi1-$LLVM_MAJOR" "libunwind-$LLVM_MAJOR" libssl3t64 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=build /out/ /
ENV LD_PRELOAD=/opt/mimalloc/lib/libmimalloc.so
WORKDIR /config
EXPOSE 9993/udp
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
    CMD ["zerotier-cli", "-D/config", "info"]
ENTRYPOINT ["/usr/sbin/zerotier-one"]
CMD ["/config"]
