"""Constrain the Mac distribution profile to this app and its own Keychain group."""
from datetime import datetime, timezone
from hashlib import sha1
from pathlib import Path
import plistlib
import subprocess
import sys


def permits(pattern, value):
    return pattern == value or (pattern.endswith(".*") and value.startswith(pattern[:-1]))


def signing_fields(profile, bundle, identity):
    grants = profile["Entitlements"]
    team, = profile["TeamIdentifier"]
    prefix, = profile["ApplicationIdentifierPrefix"]
    app_id = f"{prefix}.{bundle}"
    if not (profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc)
            and profile.get("ProvisionsAllDevices") is True
            and any(p in ("OSX", "macOS") for p in profile["Platform"])
            and not grants.get("com.apple.security.get-task-allow")
            and not grants.get("get-task-allow")
            and grants.get("com.apple.developer.team-identifier") == team
            and permits(grants.get("com.apple.application-identifier", ""), app_id)
            and any(permits(s, app_id) for s in grants.get("keychain-access-groups", []))
            and any(sha1(cert).hexdigest().upper() == identity.upper()
                    for cert in profile["DeveloperCertificates"])):
        raise ValueError("Need a current Developer ID profile matching this app, certificate and Keychain group.")
    return {"com.apple.application-identifier": app_id,
            "com.apple.developer.team-identifier": team,
            "keychain-access-groups": [app_id]}


if __name__ == "__main__":
    contents = Path(sys.argv[1]) / "Contents"
    bundle_id = plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleIdentifier"]
    decoded = subprocess.check_output(["security", "cms", "-D", "-i",
                                       str(contents / "embedded.provisionprofile")])
    fields = signing_fields(plistlib.loads(decoded), bundle_id, sys.argv[2])
    Path(sys.argv[3]).write_bytes(plistlib.dumps(fields))
