"""Select an available iPhone from the newest installed iOS runtime."""
import json
import sys

devices = json.load(sys.stdin)["devices"]
runtimes = (key for key in devices if key.startswith("com.apple.CoreSimulator.SimRuntime.iOS-"))
def version(runtime):
    return tuple(map(int, runtime.split("iOS-")[1].split("-")))

for runtime in sorted(runtimes, key=version, reverse=True):
    phones = [d for d in devices[runtime] if d.get("isAvailable") and d["name"].startswith("iPhone")]
    if phones:
        print(phones[0]["udid"])
        break
else:
    sys.exit("No available iPhone simulator found on the runner")
