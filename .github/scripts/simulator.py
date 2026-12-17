#!/usr/bin/env python3
"""Own one CI simulator across preparation, build, test, and cleanup steps."""
import argparse
import datetime
import json
import os
from pathlib import Path
import shlex
import subprocess


def simctl(*arguments, timeout=60, capture=False):
    command = ["xcrun", "simctl", *arguments]
    print(datetime.datetime.now(datetime.timezone.utc).isoformat(), shlex.join(command), flush=True)
    if capture:
        return subprocess.check_output(command, text=True, timeout=timeout)
    subprocess.run(command, check=True, timeout=timeout)


def prepare(state_path, environment_path):
    device_type = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
    runtimes = json.loads(simctl("list", "runtimes", "--json", capture=True))["runtimes"]
    available = [
        runtime for runtime in runtimes if runtime["isAvailable"]
        and runtime["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-26-")
        and any(item["identifier"] == device_type for item in runtime["supportedDeviceTypes"])
    ]
    if not available:
        raise ValueError(f"No available iOS 26.x Simulator runtime supports {device_type}")
    runtime = max(available, key=lambda item: tuple(map(int, item["version"].split("."))))
    udid = simctl(
        "create", "CI test simulator", device_type,
        runtime["identifier"], capture=True,
    ).strip()
    # Save ownership before boot so failed builds and cancellation can still clean up.
    state_path.write_text(json.dumps({"udid": udid}) + "\n")
    with environment_path.open("a") as environment:
        environment.write(f"DESTINATION=platform=iOS Simulator,id={udid}\nSIMULATOR_UDID={udid}\n")
    simctl("boot", udid)


def wait(state_path):
    state = json.loads(state_path.read_text())
    simctl("bootstatus", state["udid"], "-b", timeout=300)


def cleanup(state_path):
    if state_path.exists():
        state = json.loads(state_path.read_text())
        simctl("delete", state["udid"])
        state_path.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("prepare", "wait", "cleanup"))
    operation = parser.parse_args().operation
    state_path = Path(os.environ["RUNNER_TEMP"]) / "ci-simulator.json"
    if operation == "prepare":
        prepare(state_path, Path(os.environ["GITHUB_ENV"]))
    elif operation == "wait":
        wait(state_path)
    else:
        cleanup(state_path)


if __name__ == "__main__":
    main()
