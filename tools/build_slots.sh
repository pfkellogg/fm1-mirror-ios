#!/bin/sh
# Builds the Slot Editor's core into Frameworks/Slots.xcframework (already in this repository: only needed after a
# change in slots/). Needs Rust: rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
set -e
cd "$(dirname "$0")/../slots"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo test --release -- --test-threads=1 2>&1 | grep "test result"
for t in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do cargo build --release --lib --target $t; done
for t in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do strip -S -x target/$t/release/libslots.a 2>/dev/null; done
B=target/pack; rm -rf $B ../Frameworks/Slots.xcframework; mkdir -p $B/sim $B/include ../Frameworks
lipo -create target/aarch64-apple-ios-sim/release/libslots.a target/x86_64-apple-ios/release/libslots.a -output $B/sim/libslots.a
cp slots.h $B/include/
printf 'module SlotsCore {\n  header "slots.h"\n  export *\n}\n' > $B/include/module.modulemap
xcodebuild -create-xcframework -library target/aarch64-apple-ios/release/libslots.a -headers $B/include -library $B/sim/libslots.a -headers $B/include -output ../Frameworks/Slots.xcframework
