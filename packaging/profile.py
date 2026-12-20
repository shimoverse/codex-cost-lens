"""Constrain the Developer ID profile to the app and its selected services."""
from datetime import datetime, timezone
from hashlib import sha1
from pathlib import Path
import plistlib
import os
import subprocess
import sys


def permits(pattern, value):
    return pattern == value or (pattern.endswith(".*") and value.startswith(pattern[:-1]))


def signing_fields(profile, bundle, identity, icloud=False):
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
    fields = {"com.apple.application-identifier": app_id,
              "com.apple.developer.team-identifier": team,
              "keychain-access-groups": [app_id]}
    if icloud:
        container = "iCloud.local.costlens.CodexMeter"
        if bundle != "local.costlens.CodexMeter" or grants.get("com.apple.application-identifier") != app_id:
            raise ValueError("iCloud needs the explicit Cost Lens app ID.")
        for key, value in (("com.apple.developer.icloud-container-identifiers", container),
                           ("com.apple.developer.ubiquity-container-identifiers", container),
                           ("com.apple.developer.icloud-services", "CloudDocuments")):
            allowed = grants.get(key, [])
            # Developer ID profiles can use a scalar wildcard for services.
            # Always require the named container and sign only CloudDocuments.
            services = key == "com.apple.developer.icloud-services"
            if services and allowed == "*":
                allowed = [value]
            if not isinstance(allowed, list) or (value not in allowed and not (services and "*" in allowed)):
                raise ValueError(f"Missing iCloud profile grant for {key}")
            fields[key] = [value]
        environment = "com.apple.developer.icloud-container-environment"
        if environment in grants:
            if grants[environment] not in ("Production", "*", ["Production"]) and not (
                    isinstance(grants[environment], list) and "Production" in grants[environment]):
                raise ValueError("Need production iCloud entitlement.")
            fields[environment] = "Production"
    return fields


if __name__ == "__main__":
    contents = Path(sys.argv[1]) / "Contents"
    bundle_id = plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleIdentifier"]
    decoded = subprocess.check_output(["security", "cms", "-D", "-i",
                                       str(contents / "embedded.provisionprofile")])
    fields = signing_fields(plistlib.loads(decoded), bundle_id, sys.argv[2],
                            os.environ.get("COST_LENS_ICLOUD") == "true")
    Path(sys.argv[3]).write_bytes(plistlib.dumps(fields))
