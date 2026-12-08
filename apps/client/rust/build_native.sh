#!/usr/bin/env bash
# Build the GitChat post-quantum Rust core for the host and Android ABIs,
# then stage the shared objects where the Flutter client loads them.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLIENT="$(dirname "$ROOT")"
NDK="${ANDROID_NDK_HOME:-/home/zang/Android/Sdk/ndk/29.0.14206865}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
API=24

echo "== host (x86_64-unknown-linux-gnu) =="
cargo build --release

for target in aarch64-linux-android x86_64-linux-android; do
  echo "== $target =="
  if ! rustup target list --installed | grep -qx "$target"; then
    rustup target add "$target"
  fi
  case "$target" in
    aarch64-linux-android)
      export CC_aarch64_linux_android="$TOOLCHAIN/aarch64-linux-android$API-clang"
      export CXX_aarch64_linux_android="$TOOLCHAIN/aarch64-linux-android$API-clang++"
      export AR_aarch64_linux_android="$TOOLCHAIN/llvm-ar"
      ;;
    x86_64-linux-android)
      export CC_x86_64_linux_android="$TOOLCHAIN/x86_64-linux-android$API-clang"
      export CXX_x86_64_linux_android="$TOOLCHAIN/x86_64-linux-android$API-clang++"
      export AR_x86_64_linux_android="$TOOLCHAIN/llvm-ar"
      ;;
  esac
  cargo build --release --target "$target"
done

JNI="$CLIENT/android/app/src/main/jniLibs"
mkdir -p "$JNI/arm64-v8a" "$JNI/x86_64"
cp "$ROOT/target/aarch64-linux-android/release/libgitchat_rust_core.so" "$JNI/arm64-v8a/libgitchat_rust_core.so"
cp "$ROOT/target/x86_64-linux-android/release/libgitchat_rust_core.so" "$JNI/x86_64/libgitchat_rust_core.so"

echo "== staged =="
file "$JNI"/arm64-v8a/libgitchat_rust_core.so "$JNI"/x86_64/libgitchat_rust_core.so
echo "Done. Run 'flutter build apk --debug' and 'flutter build linux --debug' to bundle."
