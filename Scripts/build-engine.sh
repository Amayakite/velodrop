#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.37.0
archive="aria2-$version.tar.xz"
hash=60a420ad7085eb616cb6e2bdf0a7206d68ff3d37fb5a956dc44242eb2f79b66b
# OpenSSL replaces Apple's Secure Transport, which stops at TLS 1.2. The 3.5
# series is a long-term support release.
openssl_version=3.5.10
openssl_archive="openssl-$openssl_version.tar.gz"
openssl_hash=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
root="$(pwd)"
build="$root/.build/engine-$(uname -m)"
patch="$root/Scripts/aria2-scoped-headers.patch"
stamp="$(shasum -a 256 "$patch" "$root/Scripts/build-engine.sh" | shasum -a 256 | cut -d ' ' -f 1)"
jobs="$(sysctl -n hw.logicalcpu)"
mkdir -p "$build"
cd "$build"

fetch() {
    local url="$1" file="$2" expected="$3"
    if [[ ! -f "$file" ]]; then
        curl --fail --location --retry 2 --output "$file.tmp" "$url"
        mv "$file.tmp" "$file"
    fi
    printf '%s  %s\n' "$expected" "$file" | shasum -a 256 -c -
}

# Show the end of a build log when a step fails; the logs are long otherwise.
run() {
    local log="$1"
    shift
    if ! "$@" > "$log" 2>&1; then
        tail -n 60 "$log" >&2
        exit 1
    fi
}

fetch "https://github.com/aria2/aria2/releases/download/release-$version/$archive" "$archive" "$hash"
fetch "https://github.com/openssl/openssl/releases/download/openssl-$openssl_version/$openssl_archive" \
    "$openssl_archive" "$openssl_hash"

if [[ ! -x aria2c || "$(cat applied-patch 2>/dev/null || true)" != "$stamp" ]]; then
    export MACOSX_DEPLOYMENT_TARGET=14.0
    case "$(uname -m)" in
        arm64) target=darwin64-arm64 ;;
        x86_64) target=darwin64-x86_64 ;;
        *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
    esac

    rm -rf "openssl-$openssl_version" openssl
    tar -xzf "$openssl_archive"
    (
        cd "openssl-$openssl_version"
        # Static libraries only. no-module builds the legacy provider into
        # libcrypto; aria2 loads it at startup. /var/empty keeps OpenSSL from
        # loading a configuration file from a build path that may exist on another Mac.
        run ../openssl-configure.log ./Configure "$target" no-shared no-module no-tests no-docs no-apps \
            --prefix="$build/openssl" --libdir=lib --openssldir=/var/empty
        run ../openssl-make.log make -j "$jobs" build_libs
        run ../openssl-install.log make install_dev
    )

    rm -rf "aria2-$version"
    tar -xf "$archive"
    cd "aria2-$version"
    patch -p1 < "$patch"
    run ../configure.log env \
        OPENSSL_CFLAGS="-I$build/openssl/include" \
        OPENSSL_LIBS="$build/openssl/lib/libssl.a $build/openssl/lib/libcrypto.a -framework Security" \
        ./configure --without-appletls --with-openssl --without-gnutls --without-libcares \
        --without-sqlite3 --without-libssh2 --without-libxml2 --without-libexpat \
        --disable-bittorrent --disable-metalink --disable-nls
    run ../make.log make -j "$jobs"
    cp src/aria2c ../aria2c
    strip -x ../aria2c
    cd ..
    printf '%s\n' "$stamp" > applied-patch
fi

info="$("$build/aria2c" --version)"
printf '%s\n' "$info" | sed -n 1,8p
# aria2 prints OpenSSL 3 versions in its own format, such as "OpenSSL/3.5.0j".
if ! grep -q "OpenSSL/3\." <<< "$info"; then
    echo "aria2c is not linked with OpenSSL 3" >&2
    exit 1
fi
if grep -qiE "libssl|libcrypto" <<< "$(otool -L "$build/aria2c")"; then
    echo "aria2c must link OpenSSL statically" >&2
    exit 1
fi
