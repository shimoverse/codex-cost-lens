"""Run release validation against generated fixtures, without signing or contacting Firebase."""
from datetime import datetime, timedelta
from hashlib import sha1
from pathlib import Path
import os
import plistlib
import runpy
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
info = plistlib.loads((root / "Info.plist").read_bytes())
bundle = info["CFBundleIdentifier"]
app_id = "TEAM." + bundle
validate = runpy.run_path(str(root / "packaging/profile.py"))["signing_fields"]
certificate = b"fixture"
identity = sha1(certificate).hexdigest()
profile = {
    "ApplicationIdentifierPrefix": ["TEAM"], "TeamIdentifier": ["TEAM"], "Platform": ["OSX"],
    "ExpirationDate": datetime.now() + timedelta(days=14), "ProvisionsAllDevices": True,
    "DeveloperCertificates": [certificate],
    "Entitlements": {"com.apple.application-identifier": app_id,
                     "com.apple.developer.team-identifier": "TEAM",
                     "keychain-access-groups": ["TEAM.*"]},
}
assert validate(profile, bundle, identity)["keychain-access-groups"] == [app_id]
container = "iCloud.local.costlens.CodexMeter"
cloud_grants = {
    "com.apple.developer.icloud-container-identifiers": [container],
    "com.apple.developer.ubiquity-container-identifiers": [container],
    "com.apple.developer.icloud-services": ["CloudDocuments"],
    "com.apple.developer.icloud-container-environment": "Production",
}
icloud_profile = dict(profile, Entitlements={**profile["Entitlements"], **cloud_grants})
assert validate(icloud_profile, bundle, identity, icloud=True) == {
    **validate(profile, bundle, identity), **cloud_grants,
}
assert validate(icloud_profile, bundle, identity) == validate(profile, bundle, identity)
for services in ("*", ["*"], ["CloudDocuments", "CloudKit"]):
    grants = {**icloud_profile["Entitlements"], "com.apple.developer.icloud-services": services}
    assert validate(dict(profile, Entitlements=grants), bundle, identity, icloud=True) == {
        **validate(profile, bundle, identity), **cloud_grants,
    }
for key, invalid in [
    ("com.apple.application-identifier", "TEAM.*"),
    ("com.apple.developer.icloud-container-identifiers", ["iCloud.somewhere.else"]),
    ("com.apple.developer.icloud-container-identifiers", ["*"]),
    ("com.apple.developer.ubiquity-container-identifiers", "*"),
    ("com.apple.developer.ubiquity-container-identifiers", []),
    ("com.apple.developer.icloud-services", ["CloudKit"]),
    ("com.apple.developer.icloud-container-environment", ["Development"]),
]:
    try:
        validate(dict(profile, Entitlements={**icloud_profile["Entitlements"], key: invalid}),
                 bundle, identity, icloud=True)
    except ValueError:
        continue
    raise AssertionError(f"Invalid iCloud grant accepted for {key}")
for bad in [{"ExpirationDate": datetime(2000, 1, 1)}, {"DeveloperCertificates": [b"foreign"]},
            {"ProvisionsAllDevices": False}, {"Platform": ["iOS"]},
            *[{"Entitlements": {**profile["Entitlements"], key: value}} for key, value in (
                ("keychain-access-groups", ["OTHER.*"]), ("com.apple.application-identifier", "TEAM.other"),
                ("com.apple.security.get-task-allow", True))]]:
    try:
        validate(dict(profile, **bad), bundle, identity)
    except ValueError:
        continue
    raise AssertionError("Unrelated signing profile accepted")

with tempfile.TemporaryDirectory() as folder:
    app = Path(folder) / "Cost Lens.app"
    contents = app / "Contents"
    resources = contents / "Resources"
    resources.mkdir(parents=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    fixture = Path(folder) / "input.plist"
    client = dict(PROJECT_ID="demo-cost-lens", CLIENT_ID="12345-test.apps.googleusercontent.com",
                  REVERSED_CLIENT_ID="com.googleusercontent.apps.12345-test", BUNDLE_ID=bundle,
                  GCM_SENDER_ID="12345", GOOGLE_APP_ID="1:12345:ios:abcdef",
                  API_KEY="X" * 32, UNEXPECTED="must never ship")

    def install(mode, valid, **fields):
        fixture.write_bytes(plistlib.dumps(dict(client, **fields)))
        result = subprocess.run([sys.executable, str(root / "packaging/client.py"), str(app), mode],
                                env=dict(os.environ, COST_LENS_FIREBASE_PLIST=str(fixture)),
                                stderr=subprocess.PIPE)
        assert (result.returncode == 0) == valid, mode

    install("install", True)
    install("check", True)
    installed = plistlib.loads((resources / "GoogleService-Info.plist").read_bytes())
    assert "UNEXPECTED" not in installed
    for invalid in (dict(CLIENT_ID=""), dict(GCM_SENDER_ID="33333"), dict(REVERSED_CLIENT_ID="wrong"),
                    dict(BUNDLE_ID="test.other"), dict(PROJECT_ID="../invalid")):
        install("install", False, **invalid)
    installed_info = plistlib.loads((contents / "Info.plist").read_bytes())
    installed_info["FIREBASE_ANALYTICS_COLLECTION_ENABLED"] = True
    (contents / "Info.plist").write_bytes(plistlib.dumps(installed_info))
    install("check", False)
print("PASS • client configuration isolation, disabled SDK before preference check and Mac signing profile checks")
