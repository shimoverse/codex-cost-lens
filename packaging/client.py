"""Install only the client configuration and register Google's native callback."""
import os
import plistlib
import re
import sys
from pathlib import Path

app = Path(sys.argv[1]) / "Contents"
info_path = app / "Info.plist"
resource = app / "Resources" / "GoogleService-Info.plist"
info = plistlib.loads(info_path.read_bytes())
verify = sys.argv[2] == "check"
src = resource if verify else Path(os.environ["COST_LENS_FIREBASE_PLIST"])
fields = plistlib.loads(src.read_bytes())
allowed = {"CLIENT_ID", "REVERSED_CLIENT_ID", "API_KEY", "BUNDLE_ID", "GOOGLE_APP_ID",
           "PROJECT_ID", "GCM_SENDER_ID", "PLIST_VERSION", "IS_ANALYTICS_ENABLED", "IS_SIGNIN_ENABLED"}
clean = {key: fields[key] for key in allowed if key in fields}
client = clean.get("CLIENT_ID", "")
scheme = ".".join(reversed(client.split(".")))
if not (re.fullmatch(r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com", client)
        and clean.get("REVERSED_CLIENT_ID") == scheme
        and clean.get("BUNDLE_ID") == info["CFBundleIdentifier"]
        and re.fullmatch(r"[a-z][a-z0-9-]{4,28}[a-z0-9]", clean.get("PROJECT_ID", ""))
        and re.fullmatch(r"[A-Za-z0-9_-]{20,128}", clean.get("API_KEY", ""))
        and re.fullmatch(r"1:[0-9]+:ios:[a-fA-F0-9]+", clean.get("GOOGLE_APP_ID", ""))
        and str(clean.get("GCM_SENDER_ID", "")).isdigit()
        and str(clean["GCM_SENDER_ID"]) == client.split("-")[0] == clean["GOOGLE_APP_ID"].split(":")[1]):
    raise SystemExit("Invalid Firebase Apple client settings or missing Google sign-in. Check the client plist.")
if verify:
    if fields != clean or info.get("CFBundleURLTypes") != [{"CFBundleURLSchemes": [scheme]}]:
        raise SystemExit("Unexpected Firebase configuration or URL handler")
    if info.get("FIREBASE_ANALYTICS_COLLECTION_ENABLED") is not False:
        raise SystemExit("Analytics must stay disabled until the app checks the sharing preference")
else:
    resource.write_bytes(plistlib.dumps(clean))
    info["CFBundleURLTypes"] = [{"CFBundleURLSchemes": [scheme]}]
    info_path.write_bytes(plistlib.dumps(info))
