#!/bin/bash
# Run only on an ephemeral macOS CI runner. Exports an IPA; does not upload or publish it.
set -euo pipefail
for name in APPLE_TEAM_ID IOS_DISTRIBUTION_P12_BASE64 IOS_DISTRIBUTION_P12_PASSWORD IOS_APPSTORE_PROFILE_BASE64 RUNNER_TEMP; do
  if [ -z "${!name:-}" ]; then echo "Missing required configuration: $name" >&2; exit 1; fi
done
app=$(cd "$(dirname "$0")/.." && pwd)
cd "$app"
export APP_BUNDLE_ID=com.gokaybostanci.skyerdp
export RELEASE_BUILD_NUMBER=${RELEASE_BUILD_NUMBER:-1}
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo 'Invalid Team ID'; exit 1; }
[[ "$RELEASE_BUILD_NUMBER" =~ ^[0-9]+$ ]] || { echo 'Invalid build number'; exit 1; }
private_dir=$(mktemp -d "$RUNNER_TEMP/skyerdp-signing.XXXXXX")
export SIGNING_DIR="$private_dir"
keychain="$private_dir/signing.keychain-db"
keychain_password=$(openssl rand -hex 32)
profile_destination=""
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  if [ -n "$profile_destination" ]; then rm -f "$profile_destination"; fi
  rm -f "$app/project-signing-ci.json"
  rm -rf "$private_dir"
}
trap cleanup EXIT
umask 077
printf '%s' "$IOS_DISTRIBUTION_P12_BASE64" | base64 --decode > "$private_dir/distribution.p12"
printf '%s' "$IOS_APPSTORE_PROFILE_BASE64" | base64 --decode > "$private_dir/profile.mobileprovision"
security cms -D -i "$private_dir/profile.mobileprovision" > "$private_dir/profile.plist"
python3 - <<'PY'
import datetime, hashlib, json, os, pathlib, plistlib
root = pathlib.Path(os.environ['SIGNING_DIR'])
p = plistlib.loads((root / 'profile.plist').read_bytes())
team, bundle = os.environ['APPLE_TEAM_ID'], os.environ['APP_BUNDLE_ID']
assert team in p['TeamIdentifier'], 'Profile belongs to another team'
assert p['Entitlements']['application-identifier'].endswith('.' + bundle), 'Profile Bundle ID mismatch'
assert not p.get('ProvisionedDevices') and not p.get('ProvisionsAllDevices'), 'An App Store distribution profile is required'
assert not p['Entitlements'].get('get-task-allow', False), 'Development profile is not suitable'
assert p['ExpirationDate'].replace(tzinfo=datetime.timezone.utc) > datetime.datetime.now(datetime.timezone.utc), 'Profile expired'
assert len(p['DeveloperCertificates']) == 1, 'Profile must select exactly one distribution certificate'
signing_identity = hashlib.sha1(p['DeveloperCertificates'][0]).hexdigest().upper()
(root / 'uuid').write_text(p['UUID'])
options = dict(method='app-store-connect', destination='export', teamID=team, signingStyle='manual',
               signingCertificate=signing_identity, provisioningProfiles={bundle: p['UUID']},
               manageAppVersionAndBuildNumber=False, uploadSymbols=True)
(root / 'ExportOptions.plist').write_bytes(plistlib.dumps(options))
spec = {'include': [{'path': 'project.yml'}], 'settings': {'base': {
    'CURRENT_PROJECT_VERSION': os.environ['RELEASE_BUILD_NUMBER'], 'MARKETING_VERSION': '0.1.0'}},
    'targets': {'DuoDesktop': {'settings': {'base': {
        'DEVELOPMENT_TEAM': team, 'CODE_SIGN_STYLE': 'Manual',
        'CODE_SIGN_IDENTITY': signing_identity, 'PROVISIONING_PROFILE_SPECIFIER': p['UUID']}}}}}
pathlib.Path('project-signing-ci.json').write_text(json.dumps(spec))
PY
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$private_dir/distribution.p12" -P "$IOS_DISTRIBUTION_P12_PASSWORD" -k "$keychain" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
mkdir -p "$HOME/Library/MobileDevice/Provisioning Profiles" build/testflight
profile_destination="$HOME/Library/MobileDevice/Provisioning Profiles/$(cat "$private_dir/uuid").mobileprovision"
cp "$private_dir/profile.mobileprovision" "$profile_destination"
DUO_RDP=YES xcodegen generate --spec project-signing-ci.json
xcodebuild archive -project DuoDesktop.xcodeproj -scheme DuoDesktop -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/testflight/SkyeRDP.xcarchive
xcodebuild -exportArchive -archivePath build/testflight/SkyeRDP.xcarchive \
  -exportOptionsPlist "$private_dir/ExportOptions.plist" -exportPath build/testflight/export
echo 'Signed IPA exported. No upload or App Store submission was performed.'
