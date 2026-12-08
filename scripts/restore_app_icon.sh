#!/usr/bin/env bash
# Guarantees the AppIcon asset set is complete before the project is generated.
# Run from the repository root. Rewrites Contents.json and restores the 1024x1024
# PNG from scripts/AppIcon-1024.png.b64 if the PNG is missing or invalid.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import base64, os, struct, sys
d = "Assets.xcassets/AppIcon.appiconset"
png = os.path.join(d, "AppIcon-1024.png")

# Xcode matches the icon set name case-sensitively. Repos edited on iPhone/Files
# or case-insensitive systems can end up with e.g. "Appicon.appiconset".
base = "Assets.xcassets"
os.makedirs(base, exist_ok=True)
names = os.listdir(base)
wrong = [n for n in names if n.lower() == "appicon.appiconset" and n != "AppIcon.appiconset"]
for n in wrong:
    src = os.path.join(base, n)
    if "AppIcon.appiconset" in names:      # exact-case folder already exists
        import shutil
        shutil.rmtree(src)
        print("Removed duplicate wrongly-cased folder:", n)
    else:                                   # two-step rename (works on case-insensitive disks)
        tmp = os.path.join(base, "_appicon_rename_tmp")
        os.rename(src, tmp)
        os.rename(tmp, os.path.join(base, "AppIcon.appiconset"))
        names = os.listdir(base)
        print("Renamed", n, "-> AppIcon.appiconset")
os.makedirs(d, exist_ok=True)

def valid(path):
    try:
        b = open(path, "rb").read()
        if b[:8] != b"\x89PNG\r\n\x1a\n":
            return False
        w, h, _, ctype = struct.unpack(">IIBB", b[16:26])
        return (w, h) == (1024, 1024) and ctype in (0, 2)
    except OSError:
        return False

if not valid(png):
    src = "scripts/AppIcon-1024.png.b64"
    if not os.path.isfile(src):
        sys.exit("FAIL: AppIcon-1024.png is missing/invalid and scripts/AppIcon-1024.png.b64 not found")
    open(png, "wb").write(base64.b64decode(open(src).read()))
    print("Restored AppIcon-1024.png from scripts/AppIcon-1024.png.b64")
if not valid(png):
    sys.exit("FAIL: app icon is still not a 1024x1024 PNG without alpha")

open(os.path.join(d, "Contents.json"), "w").write('''{
  "images" : [
    {
      "filename" : "AppIcon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
''')
print("App icon set OK:", sorted(os.listdir(d)))
PY

echo "--- Assets.xcassets contents ---"
ls -la Assets.xcassets Assets.xcassets/AppIcon.appiconset

# On macOS runners, compile the catalog exactly as Xcode will, so any problem is
# reported here with the real actool message instead of later in the test step.
if command -v xcrun >/dev/null 2>&1 && xcrun --find actool >/dev/null 2>&1; then
  tmp="$(mktemp -d)"
  set +e
  xcrun actool Assets.xcassets --compile "$tmp" --platform iphoneos \
    --minimum-deployment-target 17.0 --target-device iphone --target-device ipad \
    --app-icon AppIcon --output-partial-info-plist "$tmp/partial.plist" \
    --output-format human-readable-text --notices --warnings --errors >"$tmp/actool.log" 2>&1
  status=$?
  set -e
  cat "$tmp/actool.log"
  if [ "$status" -ne 0 ] || grep -q "error:" "$tmp/actool.log"; then
    echo "FAIL: actool could not compile the AppIcon set (see log above)"
    exit 1
  fi
  echo "actool compiled AppIcon successfully"
fi
