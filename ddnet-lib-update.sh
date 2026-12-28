# Using a Debian 11 chroot and mingw on li, and the Mac that builds the macOS releases
# DO NOT COPY libogg, extract directly... Changing timestamps breaks the build and requires autotools (or cp -a)

cd debian11/root
rm -rf *
wget https://libsdl.org/release/SDL3-3.4.22.tar.gz
wget https://curl.se/download/curl-8.24.0.tar.gz
wget https://download.savannah.gnu.org/releases/freetype/freetype-2.15.0.tar.gz
wget http://downloads.xiph.org/releases/ogg/libogg-1.3.6.tar.gz
wget https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz
wget https://downloads.xiph.org/releases/opus/opusfile-0.12.tar.gz
wget https://sqlite.org/2026/sqlite-autoconf-3550000.tar.gz
wget https://code.videolan.org/videolan/x264/-/archive/master/x264-master.tar.bz2
wget https://ffmpeg.org/releases/ffmpeg-9.1.tar.gz
wget https://github.com/warmcat/libwebsockets/archive/v5.1.0.tar.gz
wget https://download.sourceforge.net/libpng/libpng-1.6.59.tar.gz
wget https://github.com/dbry/WavPack/releases/download/5.9.0/wavpack-5.9.0.tar.xz

# Causes issues, see https://github.com/ddnet/ddnet/pull/5475
#git clone --recurse-submodules https://github.com/jrfonseca/drmingw
#cd drmingw
#git checkout 0.9.5
#wget https://github.com/Jupeyy/drmingw/commit/08ab91c4897c04b5919d14fc2d7c21.diff
#wget https://github.com/Jupeyy/drmingw/commit/c04387280fa3c33e70cc083ff664ed.diff
## Disable wine stuff in ci/build.sh, set -DPOSIX_THREADS=ON
#patch -p1 < 08ab91c4897c04b5919d14fc2d7c21.diff
#patch -p1 < c04387280fa3c33e70cc083ff664ed.diff
#ci/build.sh
#for i in build/mingw64/bin/*.dll; do x86_64-w64-mingw32-strip -s $i; done
#for i in build/mingw32/bin/*.dll; do i686-w64-mingw32-strip -s $i; done

CURL_CONFIGURE_OPTIONS=(
	--disable-ftp
	--disable-file
	--disable-ipfs
	--disable-ldap
	--disable-rtsp
	--disable-dict
	--disable-telnet
	--disable-tftp
	--disable-pop3
	--disable-imap
	--disable-smtp
	--disable-gopher
	--disable-mqtt
	--disable-websockets
	--without-libpsl
)

LWS_CMAKE_OPTIONS=(
	-DCMAKE_BUILD_TYPE=Release
	-DLWS_IPV6=ON
	-DLWS_WITHOUT_TESTAPPS=ON
	-DLWS_WITH_MINIMAL_EXAMPLES=OFF
	-DLWS_WITH_SSL=OFF
	-DLWS_UNIX_SOCK=OFF
	-DLWS_WITHOUT_EXTENSIONS=ON
	-DLWS_WITH_SYS_SMD=OFF
	-DLWS_WITH_SECURE_STREAMS=OFF
	-DLWS_WITH_SYS_ASYNC_DNS=OFF
	-DLWS_WITH_SYS_INFO=OFF
	-DLWS_WITH_HTTP_DIGEST_AUTH=OFF
	-DLWS_WITH_UPNG=OFF
	-DLWS_WITH_GZINFLATE=OFF
	-DLWS_WITH_JPEG=OFF
	-DLWS_WITH_SVG=OFF
	-DLWS_WITH_GIF=OFF
	-DLWS_WITH_DLO=OFF
	-DLWS_WITH_LHP=OFF
	-DLWS_WITH_LHP_UA_FLASH=OFF
	-DLWS_WITH_HL=OFF
	-DLWS_WITH_HL_LANG_C=OFF
	-DLWS_WITH_HL_LANG_DIFF=OFF
	-DLWS_WITH_MD=OFF
	-DLWS_WITH_JSONRPC=OFF
	-DLWS_WITH_STUB=OFF
	-DLWS_WITH_WOL=OFF
	-DLWS_WITH_CACHE_BLOB=OFF
	-DLWS_WITH_BINDTODEVICE=OFF
	-DLWS_WITH_LIBCAP=OFF
	-DLWS_WITH_AV1_ENCODE=OFF
)

WAVPACK_CMAKE_OPTIONS=(
	-DCMAKE_BUILD_TYPE=Release
	-DCMAKE_POLICY_VERSION_MINIMUM=3.5
	-DBUILD_TESTING=OFF
	-DWAVPACK_BUILD_PROGRAMS=OFF
	-DWAVPACK_ENABLE_THREADS=OFF
	-DWAVPACK_INSTALL_CMAKE_MODULE=OFF
	-DWAVPACK_INSTALL_DOCS=OFF
	-DWAVPACK_INSTALL_PKGCONFIG_MODULE=OFF
)

rustup target add x86_64-pc-windows-gnu i686-pc-windows-gnu x86_64-apple-darwin aarch64-apple-darwin
mkdir -p zlib-rs-shim/src
cd zlib-rs-shim
cat > Cargo.toml <<'EOF'
[package]
name = "zlib-rs-shim"
version = "0.0.1"
edition = "2021"
publish = false

[lib]
crate-type = ["staticlib"]
path = "src/lib.rs"

[dependencies]
libz-rs-sys = { version = "=0.6.10", default-features = false, features = ["export-symbols", "c-allocator"] }

[profile.release]
opt-level = 3
panic = "abort"
strip = true
EOF
# no_std, so that nothing but the zlib API and libc ends up in curl and libpng:
# with default features the Rust std pulls its whole windows platform layer
# (sockets, ntdll, ...) into the DLLs.
cat > src/lib.rs <<'EOF'
//! Static archive exporting the zlib C API, implemented by zlib-rs.
#![no_std]

use core::alloc::{GlobalAlloc, Layout};

use libz_rs_sys as _;

unsafe extern "C" {
    fn abort() -> !;
}

/// zlib-rs links the `alloc` crate, so a global allocator has to exist, but it
/// never allocates through it: the `c-allocator` feature routes zlib-rs's own
/// allocations to `malloc`, and curl and libpng install their own
/// `zalloc`/`zfree` on every stream regardless. Abort instead of pretending to
/// allocate.
struct Unused;

unsafe impl GlobalAlloc for Unused {
    unsafe fn alloc(&self, _layout: Layout) -> *mut u8 {
        unsafe { abort() }
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {
        unsafe { abort() }
    }
}

#[global_allocator]
static ALLOCATOR: Unused = Unused;

#[panic_handler]
fn panic(_info: &core::panic::PanicInfo) -> ! {
    unsafe { abort() }
}

/// The precompiled `core` rlib is built with `panic=unwind`, so its unwind
/// tables reference this. We abort on panic, so it is never called.
#[no_mangle]
extern "C" fn rust_eh_personality() {}
EOF
for target in x86_64-pc-windows-gnu i686-pc-windows-gnu x86_64-apple-darwin aarch64-apple-darwin; do
	cargo build --release --target $target
	mkdir -p ../zlib-rs/$target/lib ../zlib-rs/$target/include
	cp target/$target/release/libzlib_rs_shim.a ../zlib-rs/$target/lib/libz.a
	cp ~/.cargo/registry/src/*/libz-rs-sys-0.6.10/include/zlib.h ~/.cargo/registry/src/*/libz-rs-sys-0.6.10/include/zconf.h ../zlib-rs/$target/include/
done
cd ..

cd ../..
chroot debian11 bash
cd

mkdir x86-64
cd x86-64
tar xvf ../curl-8.24.0.tar.gz
tar xvf ../libogg-1.3.6.tar.gz
tar xvf ../opus-1.6.1.tar.gz
tar xvf ../opusfile-0.12.tar.gz
tar xvf ../SDL3-3.4.22.tar.gz
tar xvf ../sqlite-autoconf-3550000.tar.gz
tar xvf ../x264-master.tar.bz2
tar xvf ../ffmpeg-9.1.tar.gz
tar xvf ../v5.1.0.tar.gz
tar xvf ../libpng-1.6.59.tar.gz
tar xvf ../wavpack-5.9.0.tar.xz

cd curl-8.24.0
./configure --with-openssl --enable-shared "${CURL_CONFIGURE_OPTIONS[@]}"
make -j4
cp lib/.libs/libcurl.so ..

cd ../libogg-1.3.6
./configure CFLAGS=-fPIC
make -j4
cp src/.libs/libogg.a ..

cd ../opus-1.6.1
./configure CFLAGS="-O2 -fPIC"
make -j4
cp .libs/libopus.a ..

cd ../opusfile-0.12
DEPS_LIBS="-lopus -logg -L/root/x86-64/opus-1.6.1/.libs/ -L/root/x86-64/libogg-1.3.6/src/.libs/" DEPS_CFLAGS="-I/root/x86-64/opus-1.6.1/include -I/root/x86-64/libogg-1.3.6/include"  ./configure --disable-http CFLAGS="-O2 -fPIC"
make -j4
cp .libs/libopusfile.a ..

cd ../SDL3-3.4.22
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_CAMERA=OFF -DSDL_WAYLAND=OFF -DSDL_RPATH=OFF
cmake --build build -j4
cp build/libSDL3.so.0.*.* ../libSDL3.so.0
strip -s ../libSDL3.so.0

cd ../sqlite-autoconf-3550000
./configure CFLAGS="-O2 -fPIC" --disable-load-extension --disable-shared
make -j4 libsqlite3.a
cp libsqlite3.a ..

cd ../x264-master
CFLAGS="-O2 -fno-fast-math" ./configure --enable-static --disable-cli --disable-gpl --disable-avs --disable-swscale --disable-lavf --disable-ffms --disable-gpac --disable-lsmash --disable-interlaced --enable-pic
CFLAGS="-O2 -fno-fast-math" make -j4
cp libx264.a ..

cd ../ffmpeg-9.1
PKG_CONFIG_PATH=/root/x86-64/x264-master/ ./configure --prefix=/root/x86-64/ffmpeg-prefix --disable-all --disable-autodetect --enable-avcodec --enable-avformat --enable-encoder=libx264,aac --enable-muxer=mp4,mov --enable-protocol=file --enable-libx264 --enable-swresample --enable-swscale --enable-gpl --extra-cflags="-fPIC -I/root/x86-64/x264-master" --extra-cxxflags="-fPIC -I/root/x86-64/x264-master" --extra-ldflags="-L/root/x86-64/x264-master -ldl" --extra-libs="-lpthread -lm" --pkg-config-flags="--static"
make -j4
cp */*.a ..
make install-headers

cd ../libwebsockets-5.1.0
CXXFLAGS=-fPIC CFLAGS=-fPIC LDFLAGS=-fPIC cmake "${LWS_CMAKE_OPTIONS[@]}" -DLWS_WITH_SHARED=OFF .
make -j4
cp lib/libwebsockets.a ..
cp lws_config.h ..

cd ../libpng-1.6.59
./configure CFLAGS="-O2 -fPIC"
make -j4
cp .libs/libpng16.a ..

cd ../wavpack-5.9.0
cmake -S . -B build "${WAVPACK_CMAKE_OPTIONS[@]}" -DBUILD_SHARED_LIBS=OFF -DCMAKE_C_FLAGS=-fPIC
cmake --build build -j4
cp build/libwavpack.a ..

cd ../..

mkdir x86
cd x86
tar xvf ../curl-8.24.0.tar.gz
tar xvf ../libogg-1.3.6.tar.gz
tar xvf ../opus-1.6.1.tar.gz
tar xvf ../opusfile-0.12.tar.gz
tar xvf ../SDL3-3.4.22.tar.gz
tar xvf ../sqlite-autoconf-3550000.tar.gz
tar xvf ../x264-master.tar.bz2
tar xvf ../ffmpeg-9.1.tar.gz
tar xvf ../v5.1.0.tar.gz
tar xvf ../libpng-1.6.59.tar.gz
tar xvf ../wavpack-5.9.0.tar.xz

cd curl-8.24.0
CFLAGS=-m32 LDFLAGS=-m32 ./configure --with-openssl --enable-shared "${CURL_CONFIGURE_OPTIONS[@]}"
CFLAGS=-m32 LDFLAGS=-m32 make -j4
cp lib/.libs/libcurl.so ..

cd ../libogg-1.3.6
CFLAGS="-m32 -fPIC" LDFLAGS=-m32 ./configure
CFLAGS="-m32 -fPIC" LDFLAGS=-m32 make -j4
cp src/.libs/libogg.a ..

cd ../opus-1.6.1
CFLAGS="-O2 -m32 -fPIC" LDFLAGS=-m32 ./configure
make -j4
cp .libs/libopus.a ..

cd ../opusfile-0.12
CFLAGS="-O2 -m32 -fPIC" LDFLAGS=-m32 DEPS_LIBS="-lopus -logg -L/root/x86/opus-1.6.1/.libs/ -L/root/x86/libogg-1.3.6/src/.libs/" DEPS_CFLAGS="-m32 -I/root/x86/opus-1.6.1/include -I/root/x86/libogg-1.3.6/include"  ./configure --disable-http
CFLAGS="-O2 -m32 -fPIC" LDFLAGS=-m32 make -j4
cp .libs/libopusfile.a ..

# The i386 variants of the dev packages are needed here, and pkg-config must be
# pointed at them, otherwise the amd64 glibconfig.h breaks the ibus build
cd ../SDL3-3.4.22
PKG_CONFIG_LIBDIR=/usr/lib/i386-linux-gnu/pkgconfig:/usr/share/pkgconfig cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS=-m32 -DCMAKE_CXX_FLAGS=-m32 -DCMAKE_SHARED_LINKER_FLAGS=-m32 -DCMAKE_EXE_LINKER_FLAGS=-m32 -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_CAMERA=OFF -DSDL_WAYLAND=OFF -DSDL_RPATH=OFF
cmake --build build -j4
cp build/libSDL3.so.0.*.* ../libSDL3.so.0
strip -s ../libSDL3.so.0

cd ../sqlite-autoconf-3550000
./configure CFLAGS="-O2 -fPIC -m32" LDFLAGS=-m32 --disable-load-extension --disable-shared
make -j4 libsqlite3.a
cp libsqlite3.a ..

cd ../x264-master
AS=nasm CFLAGS="-m32 -O2 -fno-fast-math" LDFLAGS=-m32 ./configure --enable-static --disable-cli --disable-gpl --disable-avs --disable-swscale --disable-lavf --disable-ffms --disable-gpac --disable-lsmash --disable-interlaced --enable-pic --host=i686-linux
CFLAGS="-m32 -O2 -fno-fast-math" LDFLAGS=-m32 make -j4
cp libx264.a ..

cd ../ffmpeg-9.1
PKG_CONFIG_PATH=/root/x86/x264-master ./configure --disable-all --disable-autodetect --enable-avcodec --enable-avformat --enable-encoder=libx264,aac --enable-muxer=mp4,mov --enable-protocol=file --enable-libx264 --enable-swresample --enable-swscale --enable-gpl --extra-cflags="-m32 -fPIC -I/root/x86/x264-master" --extra-cxxflags="-m32 -fPIC -I/root/x86/x264-master" --extra-ldflags="-m32 -L/root/x86/x264-master -ldl" --cpu=i686 --extra-libs="-lpthread -lm" --pkg-config-flags="--static"
make -j4
cp */*.a ..

cd ../libwebsockets-5.1.0
CXXFLAGS="-m32 -fPIC" CFLAGS="-m32 -fPIC" LDFLAGS="-m32 -fPIC" cmake "${LWS_CMAKE_OPTIONS[@]}" -DLWS_WITH_SHARED=OFF .
make -j4
cp lib/libwebsockets.a ..
cp lws_config.h ..

cd ../libpng-1.6.59
./configure CFLAGS="-O2 -m32 -fPIC" LDFLAGS=-m32 --host=i686-linux
make -j4
cp .libs/libpng16.a ..

# wavpack detects the target CPU by compiling a probe, so -m32 already selects
# its x86 assembly; CMAKE_ASM_FLAGS has to repeat it or those files are still
# assembled as 64 bit
cd ../wavpack-5.9.0
cmake -S . -B build "${WAVPACK_CMAKE_OPTIONS[@]}" -DBUILD_SHARED_LIBS=OFF -DCMAKE_C_FLAGS="-m32 -fPIC" -DCMAKE_ASM_FLAGS=-m32
cmake --build build -j4
cp build/libwavpack.a ..

cd ../..
[exit chroot]
mkdir win64
cd win64
tar xvf ../SDL3-3.4.22.tar.gz
tar xvf ../curl-8.24.0.tar.gz
tar xvf ../libogg-1.3.6.tar.gz
tar xvf ../opus-1.6.1.tar.gz
tar xvf ../opusfile-0.12.tar.gz
tar xvf ../freetype-2.15.0.tar.gz
tar xvf ../sqlite-autoconf-3550000.tar.gz
tar xvf ../x264-master.tar.bz2
tar xvf ../ffmpeg-9.1.tar.gz
tar xvf ../v5.1.0.tar.gz
tar xvf ../libpng-1.6.59.tar.gz
tar xvf ../wavpack-5.9.0.tar.xz

cd SDL3-3.4.22
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER=x86_64-w64-mingw32-gcc -DCMAKE_CXX_COMPILER=x86_64-w64-mingw32-g++ -DCMAKE_RC_COMPILER=x86_64-w64-mingw32-windres -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_CAMERA=OFF
cmake --build build -j4
cp build/SDL3.dll build/libSDL3.dll.a ..
# import lib for MSVC; gendef is not packaged, mkdef.py is in ddnet-scripts
x86_64-w64-mingw32-objdump -p build/SDL3.dll | python3 mkdef.py SDL3.dll > SDL3.def
x86_64-w64-mingw32-dlltool -d SDL3.def -D SDL3.dll -l ../SDL3.lib

cd ../curl-8.24.0
CPPFLAGS="-I/home/deen/isos/ddnet/debian11/root/zlib-rs/x86_64-pc-windows-gnu/include" LDFLAGS="-L/home/deen/isos/ddnet/debian11/root/zlib-rs/x86_64-pc-windows-gnu/lib" ./configure --host=x86_64-w64-mingw32 --with-schannel --enable-shared "${CURL_CONFIGURE_OPTIONS[@]}"
make -j4 V=1
rm lib/.libs/libcurl-4.dll
cd lib
# Long command from make with fixed dll name
cd ..
x86_64-w64-mingw32-dlltool -v --export-all-symbols -D libcurl.dll -l ../curl.lib lib/.libs/*.o
cp lib/.libs/libcurl.dll ../libcurl.dll

cd ../libogg-1.3.6
./configure --host=x86_64-w64-mingw32
make -j4
rm src/.libs/libogg-0.dll
x86_64-w64-mingw32-gcc -shared  src/.libs/framing.o src/.libs/bitwise.o    -O20 -O2   -o src/.libs/libogg.dll -Wl,--enable-auto-image-base -Xlinker --out-implib -Xlinker src/.libs/libogg.dll.a
x86_64-w64-mingw32-dlltool -v --export-all-symbols -D libogg.dll -l ../ogg.lib src/.libs/*.o
cp src/.libs/libogg.dll ../libogg.dll

cd ../opus-1.6.1
./configure --host=x86_64-w64-mingw32 CFLAGS="-O2 -D_FORTIFY_SOURCE=0"
make -j4 V=1
rm .libs/libopus-0.dll
# Long command from make with fixed dll name
x86_64-w64-mingw32-dlltool -v --export-all-symbols -D libopus.dll -l ../opus.lib src/*.o
cp .libs/libopus.dll ../libopus.dll

cd ../opusfile-0.12
DEPS_LIBS="-lopus -logg -L/home/deen/isos/ddnet/debian11/root/win64/opus-1.6.1/.libs/ -L/home/deen/isos/ddnet/debian11/root/win64/libogg-1.3.6/src/.libs/" DEPS_CFLAGS="-I/home/deen/isos/ddnet/debian11/root/win64/opus-1.6.1/include -I/home/deen/isos/ddnet/debian11/root/win64/libogg-1.3.6/include" ./configure --host=x86_64-w64-mingw32 --disable-http
make -j4 V=1
rm .libs/libopusfile-0.dll
# Long command from make with fixed dll name
x86_64-w64-mingw32-dlltool -v --export-all-symbols -D libopusfile.dll -l ../opusfile.lib src/*.o
cp .libs/libopusfile.dll ../libopusfile.dll

cd ../freetype-2.15.0
./configure --host=x86_64-w64-mingw32 --prefix=/usr/x86_64-w64-mingw32 CPPFLAGS="-I/usr/x86_64-w64-mingw32/include" LDFLAGS="-L/usr/x86_64-w64-mingw32/lib" PKG_CONFIG_LIBDIR=/usr/x86_64-w64-mingw32/lib/pkgconfig --with-png=no --with-bzip2=no --with-zlib=no --with-harfbuzz=no --with-brotli=no
make -j4 V=1
rm objs/.libs/libfreetype-6.dll
# Long command from make with fixed dll name
x86_64-w64-mingw32-dlltool -v --export-all-symbols -D libfreetype.dll -l ../freetype.lib -d objs/.libs/libfreetype-6.dll.def
cp objs/.libs/libfreetype.dll ../libfreetype.dll

cd ../sqlite-autoconf-3550000
./configure --host=x86_64-w64-mingw32 CFLAGS=-O2 --disable-load-extension --disable-static --dll-basename=sqlite3 --out-implib
make -j4
cp sqlite3.dll ..
x86_64-w64-mingw32-objdump -p sqlite3.dll | python3 mkdef.py sqlite3.dll > sqlite3.def
x86_64-w64-mingw32-dlltool -d sqlite3.def -D sqlite3.dll -l ../sqlite3.lib

cd ../x264-master
AS=nasm CFLAGS="-I/usr/x86_64-w64-mingw32/include" LDFLAGS="-L/usr/x86_64-w64-mingw32/lib" ./configure --enable-static --disable-cli --disable-gpl --disable-avs --disable-swscale --disable-lavf --disable-ffms --disable-gpac --disable-lsmash --disable-interlaced --host=x86_64-mingw32 --prefix=/usr/x86_64-w64-mingw32 --cross-prefix=x86_64-w64-mingw32-
make -j4

cd ../ffmpeg-9.1
PKG_CONFIG_PATH=/home/deen/isos/ddnet/debian11/root/win64/x264-master PKG_CONFIG_LIBDIR=/usr/x86_64-w64-mingw32/lib/pkgconfig ./configure --disable-all --disable-autodetect --enable-avcodec --enable-avformat --enable-encoder=libx264,aac --enable-muxer=mp4,mov --enable-protocol=file --enable-libx264 --enable-swresample --enable-swscale --enable-gpl --extra-cflags="-I/home/deen/isos/ddnet/debian11/root/win64/x264-master" --extra-cxxflags="-I/home/deen/isos/ddnet/debian11/root/win64/x264-master" --extra-ldflags="-L/home/deen/isos/ddnet/debian11/root/win64/x264-master -static-libgcc" --arch=x86_64 --target_os=mingw32 --cross-prefix=x86_64-w64-mingw32- --disable-static --enable-shared --extra-libs="-lpthread -lm" --pkg-config=pkg-config --pkg-config-flags="--static"
make -j4
cp libavcodec/avcodec-63.dll libavformat/avformat-63.dll libavutil/avutil-61.dll libswresample/swresample-7.dll libswscale/swscale-10.dll libavcodec/avcodec.lib libavformat/avformat.lib libavutil/avutil.lib libswresample/swresample.lib libswscale/swscale.lib ..

cd ../libwebsockets-5.1.0
cmake -DCMAKE_TOOLCHAIN_FILE=contrib/cross-w64.cmake "${LWS_CMAKE_OPTIONS[@]}" -DLWS_HAVE_PTHREAD_H=OFF -DLWS_WITH_SCHANNEL=OFF -DDISABLE_WERROR=ON -DLWS_WITH_STATIC=OFF .
make -j4
cp bin/libwebsockets.dll ..
cp lws_config.h ..
# import lib for MSVC; gendef is not packaged, mkdef.py is in ddnet-scripts
x86_64-w64-mingw32-objdump -p bin/libwebsockets.dll | python3 mkdef.py libwebsockets.dll > libwebsockets.def
x86_64-w64-mingw32-dlltool -d libwebsockets.def -D libwebsockets.dll -l ../websockets.lib

cd ../libpng-1.6.59
CPPFLAGS="-I/home/deen/isos/ddnet/debian11/root/zlib-rs/x86_64-pc-windows-gnu/include" LDFLAGS="-L/home/deen/isos/ddnet/debian11/root/zlib-rs/x86_64-pc-windows-gnu/lib" ./configure --host=x86_64-w64-mingw32
make -j4
cp .libs/libpng16-16.dll ..
x86_64-w64-mingw32-dlltool -v --export-all-symbols -D libpng16-16.dll -l ../libpng16-16.lib **/*.o

cd ../wavpack-5.9.0
cmake -S . -B build "${WAVPACK_CMAKE_OPTIONS[@]}" -DBUILD_SHARED_LIBS=ON -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER=x86_64-w64-mingw32-gcc -DCMAKE_CXX_COMPILER=x86_64-w64-mingw32-g++ -DCMAKE_RC_COMPILER=x86_64-w64-mingw32-windres -DCMAKE_SHARED_LINKER_FLAGS=-static-libgcc
cmake --build build -j4
cp build/libwavpack-1.dll ..
# import lib for MSVC; gendef is not packaged, mkdef.py is in ddnet-scripts
x86_64-w64-mingw32-objdump -p build/libwavpack-1.dll | python3 mkdef.py libwavpack-1.dll > wavpack.def
x86_64-w64-mingw32-dlltool -d wavpack.def -D libwavpack-1.dll -l ../wavpack.lib

cd ..
for i in *.dll; do x86_64-w64-mingw32-strip -s $i; done

cd ../..

mkdir win32
cd win32
tar xvf ../SDL3-3.4.22.tar.gz
tar xvf ../curl-8.24.0.tar.gz
tar xvf ../libogg-1.3.6.tar.gz
tar xvf ../opus-1.6.1.tar.gz
tar xvf ../opusfile-0.12.tar.gz
tar xvf ../freetype-2.15.0.tar.gz
tar xvf ../sqlite-autoconf-3550000.tar.gz
tar xvf ../x264-master.tar.bz2
tar xvf ../ffmpeg-9.1.tar.gz
tar xvf ../v5.1.0.tar.gz
tar xvf ../libpng-1.6.59.tar.gz
tar xvf ../wavpack-5.9.0.tar.xz

cd SDL3-3.4.22
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER=i686-w64-mingw32-gcc -DCMAKE_CXX_COMPILER=i686-w64-mingw32-g++ -DCMAKE_RC_COMPILER=i686-w64-mingw32-windres -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_CAMERA=OFF
cmake --build build -j4
cp build/SDL3.dll build/libSDL3.dll.a ..
# import lib for MSVC; gendef is not packaged, mkdef.py is in ddnet-scripts
i686-w64-mingw32-objdump -p build/SDL3.dll | python3 mkdef.py SDL3.dll > SDL3.def
i686-w64-mingw32-dlltool -d SDL3.def -D SDL3.dll -l ../SDL3.lib

cd ../curl-8.24.0
CPPFLAGS="-I/home/deen/isos/ddnet/debian11/root/zlib-rs/i686-pc-windows-gnu/include" LDFLAGS="-L/home/deen/isos/ddnet/debian11/root/zlib-rs/i686-pc-windows-gnu/lib" ./configure --host=i686-w64-mingw32 --with-schannel --enable-shared "${CURL_CONFIGURE_OPTIONS[@]}"
make -j4 V=1
rm lib/.libs/libcurl-4.dll
cd lib
# Long command from make with fixed dll name
cd ..
i686-w64-mingw32-dlltool -v --export-all-symbols -D libcurl.dll -l ../curl.lib lib/.libs/*.o
cp lib/.libs/libcurl.dll ../libcurl.dll

cd ../libogg-1.3.6
./configure --host=i686-w64-mingw32
make -j4
rm src/.libs/libogg-0.dll
i686-w64-mingw32-gcc -shared  src/.libs/framing.o src/.libs/bitwise.o    -O20 -O2   -o src/.libs/libogg.dll -Wl,--enable-auto-image-base -Xlinker --out-implib -Xlinker src/.libs/libogg.dll.a
i686-w64-mingw32-dlltool -v --export-all-symbols -D libogg.dll -l ../ogg.lib src/.libs/*.o
cp src/.libs/libogg.dll ../libogg.dll

cd ../opus-1.6.1
./configure --host=i686-w64-mingw32 CFLAGS="-O2 -D_FORTIFY_SOURCE=0"
make -j4 V=1
rm .libs/libopus-0.dll
# Long command from make with fixed dll name
i686-w64-mingw32-dlltool -v --export-all-symbols -D libopus.dll -l ../opus.lib src/*.o
cp .libs/libopus.dll ../libopus.dll

cd ../opusfile-0.12
DEPS_LIBS="-lopus -logg -L/home/deen/isos/ddnet/debian11/root/win32/opus-1.6.1/.libs/ -L/home/deen/isos/ddnet/debian11/root/win32/libogg-1.3.6/src/.libs/" DEPS_CFLAGS="-I/home/deen/isos/ddnet/debian11/root/win32/opus-1.6.1/include -I/home/deen/isos/ddnet/debian11/root/win32/libogg-1.3.6/include" ./configure --host=i686-w64-mingw32 --disable-http
make -j4 V=1
rm .libs/libopusfile-0.dll
# Long command from make with fixed dll name
i686-w64-mingw32-dlltool -v --export-all-symbols -D libopusfile.dll -l ../opusfile.lib src/*.o
cp .libs/libopusfile.dll ../libopusfile.dll

cd ../freetype-2.15.0
./configure --host=i686-w64-mingw32 --prefix=/usr/i686-w64-mingw32 CPPFLAGS="-I/usr/i686-w64-mingw32/include" LDFLAGS="-L/usr/i686-w64-mingw32/lib" PKG_CONFIG_LIBDIR=/usr/i686-w64-mingw32/lib/pkgconfig --with-png=no --with-bzip2=no --with-zlib=no --with-harfbuzz=no --with-brotli=no
make -j4 V=1
# Long command from make with fixed dll name
i686-w64-mingw32-dlltool -v --export-all-symbols -D libfreetype.dll -l ../freetype.lib -d objs/.libs/libfreetype-6.dll.def
cp objs/.libs/libfreetype.dll ../libfreetype.dll

cd ../sqlite-autoconf-3550000
./configure --host=i686-w64-mingw32 CFLAGS=-O2 --disable-load-extension --disable-static --dll-basename=sqlite3 --out-implib
make -j4
cp sqlite3.dll ..
i686-w64-mingw32-objdump -p sqlite3.dll | python3 mkdef.py sqlite3.dll > sqlite3.def
i686-w64-mingw32-dlltool -d sqlite3.def -D sqlite3.dll -l ../sqlite3.lib

cd ../x264-master
AS=nasm CFLAGS="-I/usr/i686-w64-mingw32/include" LDFLAGS="-L/usr/i686-w64-mingw32/lib" ./configure --enable-static --disable-cli --disable-gpl --disable-avs --disable-swscale --disable-lavf --disable-ffms --disable-gpac --disable-lsmash --disable-interlaced --host=i686-mingw32 --prefix=/usr/i686-w64-mingw32 --cross-prefix=i686-w64-mingw32-
make -j4

cd ../ffmpeg-9.1
PKG_CONFIG_PATH=/home/deen/isos/ddnet/debian11/root/win32/x264-master PKG_CONFIG_LIBDIR=/usr/i686-w64-mingw32/lib/pkgconfig ./configure --disable-all --disable-autodetect --enable-avcodec --enable-avformat --enable-encoder=libx264,aac --enable-muxer=mp4,mov --enable-protocol=file --enable-libx264 --enable-swresample --enable-swscale --enable-gpl --extra-cflags="-I/home/deen/isos/ddnet/debian11/root/win32/x264-master" --extra-cxxflags="-I/home/deen/isos/ddnet/debian11/root/win32/x264-master" --extra-ldflags="-L/home/deen/isos/ddnet/debian11/root/win32/x264-master" --arch=i686 --target_os=mingw32 --cross-prefix=i686-w64-mingw32- --disable-static --enable-shared --extra-libs="-lpthread -lm" --pkg-config=pkg-config --pkg-config-flags="--static"
make -j4
cp libavcodec/avcodec-63.dll libavformat/avformat-63.dll libavutil/avutil-61.dll libswresample/swresample-7.dll libswscale/swscale-10.dll libavcodec/avcodec.lib libavformat/avformat.lib libavutil/avutil.lib libswresample/swresample.lib libswscale/swscale.lib ..

cd ../libwebsockets-5.1.0
cmake -DCMAKE_TOOLCHAIN_FILE=contrib/cross-w32.cmake "${LWS_CMAKE_OPTIONS[@]}" -DLWS_HAVE_PTHREAD_H=OFF -DLWS_WITH_SCHANNEL=OFF -DDISABLE_WERROR=ON -DLWS_WITH_STATIC=OFF .
make -j4
cp bin/libwebsockets.dll ..
cp lws_config.h ..
# import lib for MSVC; gendef is not packaged, mkdef.py is in ddnet-scripts
i686-w64-mingw32-objdump -p bin/libwebsockets.dll | python3 mkdef.py libwebsockets.dll > libwebsockets.def
i686-w64-mingw32-dlltool -d libwebsockets.def -D libwebsockets.dll -l ../websockets.lib

cd ../libpng-1.6.59
CPPFLAGS="-I/home/deen/isos/ddnet/debian11/root/zlib-rs/i686-pc-windows-gnu/include" LDFLAGS="-L/home/deen/isos/ddnet/debian11/root/zlib-rs/i686-pc-windows-gnu/lib" ./configure --host=i686-w64-mingw32
make -j4
cp .libs/libpng16-16.dll ..
i686-w64-mingw32-dlltool -v --export-all-symbols -D libpng16-16.dll -l ../libpng16-16.lib **/*.o

cd ../wavpack-5.9.0
cmake -S . -B build "${WAVPACK_CMAKE_OPTIONS[@]}" -DBUILD_SHARED_LIBS=ON -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER=i686-w64-mingw32-gcc -DCMAKE_CXX_COMPILER=i686-w64-mingw32-g++ -DCMAKE_RC_COMPILER=i686-w64-mingw32-windres -DCMAKE_SHARED_LINKER_FLAGS=-static-libgcc
cmake --build build -j4
cp build/libwavpack-1.dll ..
# import lib for MSVC; gendef is not packaged, mkdef.py is in ddnet-scripts
i686-w64-mingw32-objdump -p build/libwavpack-1.dll | python3 mkdef.py libwavpack-1.dll > wavpack.def
i686-w64-mingw32-dlltool -d wavpack.def -D libwavpack-1.dll -l ../wavpack.lib

cd ..
for i in *.dll; do i686-w64-mingw32-strip -s $i; done

cd ../..

mkdir mac-$A
cd mac-$A
D=$PWD
tar xvf ../curl-8.24.0.tar.gz
tar xvf ../libogg-1.3.6.tar.gz
tar xvf ../opus-1.6.1.tar.gz
tar xvf ../opusfile-0.12.tar.gz
tar xvf ../SDL3-3.4.22.tar.gz
tar xvf ../freetype-2.15.0.tar.gz
tar xvf ../x264-master.tar.bz2
tar xvf ../ffmpeg-9.1.tar.gz
tar xvf ../v5.1.0.tar.gz
tar xvf ../libpng-1.6.59.tar.gz
tar xvf ../wavpack-5.9.0.tar.xz

SDK=$(xcrun --sdk macosx --show-sdk-path)
export SDKROOT=$SDK
export CC="$(xcrun -f clang) -arch $A"
export CXX="$(xcrun -f clang++) -arch $A"
MF="-mmacosx-version-min=$MIN -isysroot $SDK"
CMAKE=$(which cmake)
NINJA=$(which ninja)
PKGCONFIG=$(which pkg-config)
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/opt/nasm/bin
export PKG_CONFIG=/usr/bin/false
unset PKG_CONFIG_PATH CMAKE_C_COMPILER_LAUNCHER CMAKE_CXX_COMPILER_LAUNCHER CMAKE_GENERATOR
CM=(-G Ninja -DCMAKE_MAKE_PROGRAM=$NINJA -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=$A -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN -DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_SYSTEM_PROCESSOR=$A -DCMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF "-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" -DCMAKE_FIND_FRAMEWORK=LAST)

git clone https://boringssl.googlesource.com/boringssl
cd boringssl
git checkout c7106ddc0d6b65b3bfbc82513f521ab7f53dbe94
$CMAKE -S . -B build "${CM[@]}" -DBUILD_TESTING=OFF -DCMAKE_C_FLAGS="-fno-ident" -DCMAKE_CXX_FLAGS="-fno-ident -Wno-error=#warnings" -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG -g0" -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG -g0"
$CMAKE --build build --target crypto ssl
cp build/libcrypto.a build/libssl.a ..

cd ../curl-8.24.0
CURL_DISABLE=()
for p in DICT FILE FTP GOPHER IMAP IPFS LDAP LDAPS MQTT POP3 RTSP SMTP TELNET TFTP WEBSOCKETS; do CURL_DISABLE+=(-DCURL_DISABLE_$p=ON); done
$CMAKE -S . -B build "${CM[@]}" -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_CURL_EXE=OFF -DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF "${CURL_DISABLE[@]}" -DCURL_ENABLE_SSL=ON -DCURL_USE_OPENSSL=ON -DOPENSSL_ROOT_DIR=$D/boringssl -DOPENSSL_INCLUDE_DIR=$D/boringssl/include -DOPENSSL_CRYPTO_LIBRARY=$D/boringssl/build/libcrypto.a -DOPENSSL_SSL_LIBRARY=$D/boringssl/build/libssl.a -DUSE_APPLE_SECTRUST=ON -DCURL_USE_LIBPSL=OFF -DCURL_USE_LIBSSH2=OFF -DCURL_USE_LIBSSH=OFF -DUSE_NGHTTP2=OFF -DUSE_LIBIDN2=OFF -DUSE_APPLE_IDN=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DCURL_ZLIB=ON -DCURL_USE_GSSAPI=OFF -DUSE_LIBRTMP=OFF
$CMAKE --build build
cp build/lib/libcurl.a ..

cd ../libogg-1.3.6
./configure --host=$H CFLAGS="$MF" LDFLAGS="$MF" --disable-shared
make -j4
cp src/.libs/libogg.a ..

cd ../opus-1.6.1
./configure --host=$H CFLAGS="-O2 $MF" LDFLAGS="$MF" --disable-shared --disable-doc --disable-extra-programs
make -j4
cp .libs/libopus.a ..

cd ../opusfile-0.12
DEPS_LIBS="-lopus -logg -L$D/opus-1.6.1/.libs/ -L$D/libogg-1.3.6/src/.libs/" DEPS_CFLAGS="-I$D/opus-1.6.1/include -I$D/libogg-1.3.6/include" ./configure --host=$H CFLAGS="-O2 $MF" LDFLAGS="$MF" --disable-http --disable-shared
make -j4
cp .libs/libopusfile.a ..

cd ../SDL3-3.4.22
$CMAKE -S . -B build "${CM[@]}" -DSDL_FRAMEWORK=ON -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_CAMERA=OFF -DSDL_HIDAPI_LIBUSB=OFF
$CMAKE --build build
cp -a build/SDL3.framework ..

cd ../freetype-2.15.0
./configure --host=$H CFLAGS="-O2 $MF" LDFLAGS="$MF" --with-png=no --with-bzip2=no --with-zlib=no --with-harfbuzz=no --with-brotli=no ac_cv_header_hvf_Scaler_h=no
make -j4
cp objs/.libs/libfreetype.6.dylib ..

cd ../x264-master
if [ $A = x86_64 ]; then export AS=nasm; fi
./configure --enable-static --disable-cli --disable-gpl --disable-avs --disable-swscale --disable-lavf --disable-ffms --disable-gpac --disable-lsmash --disable-interlaced --host=$H --extra-cflags="$MF" --extra-ldflags="$MF"
make -j4
unset AS

cd ../ffmpeg-9.1
PKG_CONFIG_LIBDIR=$D/x264-master ./configure --disable-all --disable-autodetect --enable-avcodec --enable-avformat --enable-encoder=libx264,aac --enable-muxer=mp4,mov --enable-protocol=file --enable-libx264 --enable-swresample --enable-swscale --enable-gpl --extra-cflags="$MF -I../x264-master" --extra-cxxflags="$MF -I../x264-master" --extra-ldflags="$MF -L../x264-master" --arch=$A --target_os=darwin --enable-cross-compile --cc="$CC" --cxx="$CXX" --disable-static --enable-shared --install-name-dir=@rpath --pkg-config=$PKGCONFIG
make -j4
cp libavcodec/libavcodec.63.dylib libavformat/libavformat.63.dylib libavutil/libavutil.61.dylib libswresample/libswresample.7.dylib libswscale/libswscale.10.dylib ..

cd ../libwebsockets-5.1.0
$CMAKE -S . -B build "${CM[@]}" -DCMAKE_INSTALL_NAME_DIR=@rpath -DCMAKE_C_FLAGS="$MF" "${LWS_CMAKE_OPTIONS[@]}" -DLWS_WITH_STATIC=OFF
$CMAKE --build build
cp build/lib/libwebsockets.23.dylib ..
cp build/lws_config.h ..

cd ../libpng-1.6.59
CPPFLAGS="-I$D/../zlib-rs/$H/include" LDFLAGS="$MF -L$D/../zlib-rs/$H/lib" ./configure --host=$H CFLAGS="-O2 $MF" --disable-static
make -j4
cp .libs/libpng16.16.dylib ..

cd ../wavpack-5.9.0
$CMAKE -S . -B build "${CM[@]}" "${WAVPACK_CMAKE_OPTIONS[@]}" -DBUILD_SHARED_LIBS=OFF -DCMAKE_C_FLAGS="$MF"
$CMAKE --build build
cp build/libwavpack.a ..

# The public wavpack.h in ddnet-libs/wavpack/include is the one from the source
# tarball (include/wavpack.h); it is identical for every platform.

# fix output paths in shared libs on macOS:
install_name_tool -id @rpath/libpng16.16.dylib libpng16.16.dylib
install_name_tool -id @rpath/libfreetype.6.dylib libfreetype.6.dylib

# create fat binaries for mac
rm -rf libfat; mkdir libfat; for i in lib64/*.dylib; do lipo -create $i libarm64/${i:t} -output libfat/${i:t}; done
mkdir libfat; for i in lib64/*.a; do lipo -create $i libarm64/${i:t} -output libfat/${i:t}; done
cd sdl/mac; rm -rf libfat/SDL3.framework; cp -a lib64/SDL3.framework libfat/SDL3.framework; rm libfat/SDL3.framework/Versions/A/SDL3; lipo -create lib64/SDL3.framework/Versions/A/SDL3 libarm64/SDL3.framework/Versions/A/SDL3 -output libfat/SDL3.framework/Versions/A/SDL3

# sign all arm64 and fat dylibs, after install_name_tool and lipo since both invalidate the signature
for i in **/libarm64/*.dylib **/libfat/*.dylib sdl/mac/libarm64/SDL3.framework sdl/mac/libfat/SDL3.framework; do codesign -f -s - $i; done

# The SDL3 headers in ddnet-libs (sdl/include/<platform>/SDL3/) are just the
# SDL3-x.y.z/include/ tree, the same one gen_libs.sh copies for android/webasm.
# ddnet-libs/sdl/webasm and sdl/android (and sdl/java) come from that script.

# The lws_config.h files collected above go into the per-platform ddnet-libs
# include dirs (websockets/include/{windows,mac,linux}/lws_config.h, next to the
# lws headers); lws only generates it per build. The windows file combines the
# x86/x64 and arm64 configs behind an architecture #if.

# Windows arm64 is not built above; it uses the llvm-mingw docker lane from
# ddnet#8800, now release/docker in this repo. It builds the same zlib-rs shim,
# so its curl and libpng use zlib-rs too:
#   cd release/docker
#   docker build --platform linux/amd64 -f Dockerfile.libs-winarm64 -t ddnet-libs-winarm64 .
#   docker run --rm --platform linux/amd64 -v ./output:/output ddnet-libs-winarm64
# Dockerfile.libs-windows (PLATFORM=64/32) and Dockerfile.libs-linux are docker
# equivalents of the chroot sections above.
