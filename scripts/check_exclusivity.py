#!/usr/bin/env python3
"""Fail a build gate when Swift compilation did not use the requested checks."""
import argparse
from pathlib import Path
import shlex

CORE_MODULES = {"Bubilator88Core", "Z80", "Peripherals", "FMSynthesis", "PC88Types", "Logging"}


def check_arguments(arguments, mode):
    values = []
    for index, argument in enumerate(arguments):
        if argument.startswith("-enforce-exclusivity="):
            values.append(argument.split("=", 1)[1])
        elif argument == "-enforce-exclusivity" and index + 1 < len(arguments):
            values.append(arguments[index + 1])
    if not values or any(value != mode for value in values):
        raise ValueError(f"expected explicit {mode} exclusivity, found {values}")
    if "-Ounchecked" in arguments:
        raise ValueError("-Ounchecked is not permitted")


def compiler_commands(path, modules):
    """Yield ``(module, arguments)`` for each compiler command line in a verbose build log."""
    for line in Path(path).read_text(errors="replace").splitlines():
        if "swiftc" not in line and "swift-frontend" not in line:
            continue
        arguments = shlex.split(line)
        if "-module-name" not in arguments:
            continue
        module = arguments[arguments.index("-module-name") + 1]
        if module in modules:
            yield module, arguments


def check_log(path, expected, mode):
    """Check every compiler command line in a verbose build log for ``expected`` modules."""
    found = set()
    for module, arguments in compiler_commands(path, expected):
        check_arguments(arguments, mode)
        found.add(module)
    if found != expected:
        raise ValueError(f"missing compiler commands for: {sorted(expected - found)}; use a fresh build directory")
    return sorted(found)


def check_swiftpm(path, mode):
    """Check a ``swift build -v`` / ``swift test -v`` log of the core."""
    return check_log(path, CORE_MODULES, mode)


def check_xcode(path, mode):
    return check_log(path, CORE_MODULES | {"Bubilator88"}, mode)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", required=True, choices=("checked", "unchecked"))
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--swiftpm-log", type=Path, help="verbose (-v) SwiftPM build log")
    source.add_argument("--xcode-log", type=Path)
    args = parser.parse_args()
    if args.swiftpm_log:
        modules = check_swiftpm(args.swiftpm_log, args.mode)
    else:
        modules = check_xcode(args.xcode_log, args.mode)
    print(f"Verified {args.mode} exclusivity: {', '.join(modules)}")


if __name__ == "__main__":
    main()
