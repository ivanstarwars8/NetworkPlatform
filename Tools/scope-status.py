"""Read-only delivery check scoped to Go Bull Smart Engine, with no tester data."""
import os
from pathlib import Path
import runpy
import sys

call = runpy.run_path(str(Path(__file__).with_name("asc.py")))["call"]
build = os.environ["SCOPE_STATUS_BUILD"]
if not build.isdigit() or int(build) < 404:
    sys.exit("Expected a Scope build number")
app = "6833782634"
a = call("GET", "/v1/apps/" + app)["data"]["attributes"]
if a.get("bundleId") != "com.gbnconnect.app":
    sys.exit("Unexpected app identity")
print("Scope name confirmed:", a.get("name") == "Go Bull Smart Engine")
data = call("GET", "/v1/builds", {"filter[app]": app, "filter[version]": build,
                                      "include": "buildBetaDetail,preReleaseVersion"})
if len(data["data"]) != 1:
    sys.exit("Expected one build")
record = data["data"][0]
b = record["attributes"]
print("Build", b.get("version"), b.get("processingState"), "minimum OS", b.get("minOsVersion"),
      "expired", b.get("expired"), "encryption declaration answered", b.get("usesNonExemptEncryption") is not None)
for row in data.get("included", []):
    attributes = row["attributes"]
    if row["type"] == "buildBetaDetails":
        print("Internal state:", attributes.get("internalBuildState"))
    elif row["type"] == "preReleaseVersions":
        print("Train", attributes.get("version"), attributes.get("platform"))
