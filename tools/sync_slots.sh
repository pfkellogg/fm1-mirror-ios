#!/bin/sh
# The Slot Editor's core is the desktop app's own code, and its editor the Android app's: copied here as they are,
# with calls.rs (plain C calls) where Android has Java's. Usage: tools/sync_slots.sh [the Android app's folder]
set -e
here=$(cd "$(dirname "$0")/.." && pwd); from=${1:-$here/../fm1-android-newlook}/slots-jni
rm -rf "$here/slots/src/core" "$here/slots/cpal" "$here/slots/dirs"
cp -R "$from/src/core" "$here/slots/src/core"
for d in cpal dirs; do mkdir -p "$here/slots/$d/src"; cp "$from/$d/Cargo.toml" "$here/slots/$d/"; cp "$from/$d/src/"*.rs "$here/slots/$d/src/"; done
{
  echo "// Made by tools/sync_slots.sh from the Android app's slots-jni/src/lib.rs: change it there."
  awk '/^type Env/{exit} /^use jni/{next} {print}' "$from/src/lib.rs" | sed 's/^\/\/!/\/\//'
  echo 'include!("calls.rs");'
  echo
  awk '/^#\[cfg\(test\)\]$/{p=1} p{print}' "$from/src/lib.rs"
} > "$here/slots/src/lib.rs"
