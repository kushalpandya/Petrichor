"""Packs the keys declared in Secrets.xcconfig.template, with their values from Secrets.xcconfig, into
IntegrationKeys.bin: a version byte (1), a random 32-byte key, then the JSON object XORed with that key.

Usage: python3 -I pack-integration-keys.py <Secrets.xcconfig.template> <Secrets.xcconfig> <output>
"""

import json
import os
import sys


def read_assignments(path):
    values = {}
    with open(path, encoding="utf-8") as config:
        for line in config:
            line = line.strip()
            if line and not line.startswith("//") and "=" in line:
                name, value = (part.strip() for part in line.split("=", 1))
                values[name] = value
    return values


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: pack-integration-keys.py <Secrets.xcconfig.template> <Secrets.xcconfig> <output>")
    template, secrets, output = sys.argv[1:]
    configured = read_assignments(secrets)
    values = {name: configured.get(name, "") for name in read_assignments(template)}

    key = os.urandom(32)
    body = json.dumps(values, separators=(",", ":")).encode("utf-8")
    with open(output, "wb") as out:
        out.write(bytes([1]) + key + bytes(b ^ key[i % len(key)] for i, b in enumerate(body)))


if __name__ == "__main__":
    main()
