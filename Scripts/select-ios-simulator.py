#!/usr/bin/env python3
"""Select an available real iPhone simulator from simctl's JSON inventory.

Print only the UDID to stdout so callers can safely assign its output. GitHub
runners may explicitly create a simulator when their inventory has no devices;
local commands never create or boot a device by default.
"""
import argparse
import json
import re
import subprocess
import sys

PREFERRED_IPHONES = [
    "iPhone 17 Pro",
    "iPhone 17",
    "iPhone 16 Pro",
    "iPhone 16",
    "iPhone 16e",
    "iPhone 15 Pro",
    "iPhone 15",
]


def load_json(*args):
    return json.loads(subprocess.check_output(["xcrun", "simctl", *args], text=True))


def runtime_version(identifier):
    # The identifier has a fixed prefix; parse just the iOS version.
    return tuple(int(part) for part in re.findall(r"\d+", identifier.split(".iOS-", 1)[-1]))


def phone_preference(name):
    try:
        return PREFERRED_IPHONES.index(name)
    except ValueError:
        return len(PREFERRED_IPHONES)


def choose_device(inventory):
    candidates = [
        (runtime, device)
        for runtime, devices in inventory["devices"].items()
        if ".iOS-" in runtime
        for device in devices
        if device.get("isAvailable") and device["name"].startswith("iPhone")
    ]
    # First prefer the newest OS runtime, then a well-supported phone model.
    # UDID breaks ties deterministically when a runner has duplicate names.
    candidates.sort(key=lambda entry: (
        phone_preference(entry[1]["name"]), entry[1]["name"], entry[1]["udid"]
    ))
    return max(candidates, key=lambda entry: runtime_version(entry[0]), default=None)


def create_device(inventory):
    runtimes = [
        runtime for runtime in inventory["runtimes"]
        if runtime.get("isAvailable") and runtime.get("platform") == "iOS"
    ]
    phones = [
        device for device in inventory["devicetypes"]
        if device.get("productFamily") == "iPhone"
    ]
    if not runtimes:
        raise RuntimeError("No available iOS simulator runtime found.")
    if not phones:
        raise RuntimeError("No iPhone simulator device type found.")
    for runtime in sorted(runtimes, key=lambda r: runtime_version(r["identifier"]), reverse=True):
        for phone in sorted(phones, key=lambda d: (phone_preference(d["name"]), d["name"])):
            # Older runtimes may reject newer hardware models.
            created = subprocess.run(
                ["xcrun", "simctl", "create", f"CI {phone['name']}", phone["identifier"], runtime["identifier"]],
                text=True, capture_output=True,
            )
            if created.returncode == 0 and created.stdout.strip():
                return runtime["identifier"], {
                    "name": phone["name"], "udid": created.stdout.strip()
                }
    raise RuntimeError("Could not create an iPhone simulator for an available iOS runtime.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--create-if-missing", action="store_true")
    args = parser.parse_args()
    try:
        selected = choose_device(load_json("list", "devices", "available", "-j"))
        if selected is None and args.create_if_missing:
            selected = create_device(load_json("list", "-j", "devicetypes", "runtimes"))
        if selected is None:
            raise RuntimeError("No available iPhone simulator found. Install a runtime or pass --create-if-missing.")
    except (RuntimeError, subprocess.CalledProcessError, OSError, ValueError, KeyError) as error:
        print(f"Simulator selection failed: {error}", file=sys.stderr)
        return 1
    runtime, device = selected
    print(f"Selected simulator: {device['name']} ({runtime}) [{device['udid']}]", file=sys.stderr)
    print(device["udid"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
