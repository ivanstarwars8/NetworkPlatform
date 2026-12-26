"""Rename only the editable draft for this project's existing iOS listing. Never submit or publish."""
import runpy
from pathlib import Path
import sys

call = runpy.run_path(str(Path(__file__).with_name("asc.py")))["call"]
app = "/v1/apps/6833782634"
old, new = "GO BULL Scope", "Go Bull Smart Engine"
record = call("GET", app)["data"]["attributes"]
if record["bundleId"] != "com.gbnconnect.app":
    sys.exit("Unexpected app identity")
print("Existing name matches original:", record["name"] == old)
infos = call("GET", app + "/appInfos")["data"]
for info in infos:
    state = info["attributes"].get("appStoreState") or info["attributes"].get("state")
    print("Record state:", state)
    if state not in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"):
        continue
    localizations = call("GET", "/v1/appInfos/" + info["id"] + "/appInfoLocalizations", {"limit": 50})["data"]
    for row in localizations:
        name, locale = row["attributes"]["name"], row["attributes"]["locale"]
        if name == new:
            print(locale, "already matches Go Bull Smart Engine")
        elif name == old:
            path = "/v1/appInfoLocalizations/" + row["id"]
            if "--apply" in sys.argv:
                call("PATCH", path, body={"data": {"type": "appInfoLocalizations", "id": row["id"], "attributes": {"name": new}}})
                if call("GET", path)["data"]["attributes"]["name"] != new:
                    sys.exit("Rename verification failed")
                print(locale, "Go Bull Smart Engine verified")
            else:
                print(locale, "original name verified, no changes")
        else:
            print(locale, "unchanged (different name)")
