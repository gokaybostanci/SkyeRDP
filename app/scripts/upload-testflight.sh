#!/bin/bash
set -euo pipefail
for name in ASC_KEY_ID ASC_ISSUER_ID ASC_PRIVATE_KEY_BASE64 RUNNER_TEMP; do
  test -n "${!name:-}" || { echo "Missing: $name" >&2; exit 1; }
done
[[ "$ASC_KEY_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo 'Invalid API key ID'; exit 1; }
export IPA_ROOT="$1"
ipa=$(python3 - <<'PY'
import os, pathlib, plistlib, zipfile
files = list(pathlib.Path(os.environ['IPA_ROOT']).rglob('*.ipa'))
assert len(files) == 1, 'Expected exactly one IPA'
with zipfile.ZipFile(files[0]) as z:
    infos = [n for n in z.namelist() if n.startswith('Payload/') and n.count('/') == 2 and n.endswith('.app/Info.plist')]
    assert len(infos) == 1, 'Expected one application'
    info = plistlib.loads(z.read(infos[0]))
    assert info['CFBundleIdentifier'] == 'com.gokaybostanci.skyerdp', 'Wrong application Bundle ID'
print(files[0])
PY
)
key_dir="$HOME/.appstoreconnect/private_keys"
mkdir -p "$key_dir"
key_path="$key_dir/AuthKey_${ASC_KEY_ID}.p8"
test ! -e "$key_path" || { echo 'Refusing to overwrite an existing API key'; exit 1; }
trap 'rm -f "$key_path"' EXIT
umask 077
printf '%s' "$ASC_PRIVATE_KEY_BASE64" | base64 --decode > "$key_path"
xcrun altool --validate-app --file "$ipa" --type ios --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
xcrun altool --upload-app --file "$ipa" --type ios --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
echo 'Upload accepted. Check App Store Connect processing before enabling TestFlight testing.'
