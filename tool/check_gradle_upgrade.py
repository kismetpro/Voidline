"""Review Gradle's generated SHA-256 inventory without editing it."""

import argparse
import re
import xml.etree.ElementTree as ET
from pathlib import Path

NS = "{https://schema.gradle.org/dependency-verification}"
Artifact = tuple[str, str, str, str]


def inventory(xml: bytes) -> dict[Artifact, str]:
    root = ET.fromstring(xml)  # noqa: S314 - Gradle-generated files on the runner
    if root.tag != NS + "verification-metadata" or [node.tag for node in root] != [
        NS + "configuration",
        NS + "components",
    ]:
        raise ValueError("Unexpected Gradle verification document")
    config, components = root
    if [(node.tag, node.text, len(node)) for node in config] != [
        (NS + "verify-metadata", "true", 0),
        (NS + "verify-signatures", "false", 0),
    ]:
        raise ValueError("Gradle verification policy changed")
    entries = {}
    for component in components:
        if component.tag != NS + "component" or not len(component):
            raise ValueError("Expected Gradle component with artifacts")
        for artifact in component:
            if artifact.tag != NS + "artifact" or len(artifact) != 1:
                raise ValueError("Expected one checksum per Gradle artifact")
            checksum = artifact[0]
            digest = checksum.get("value", "")
            if (
                checksum.tag != NS + "sha256"
                or len(checksum)
                or not re.fullmatch("[a-f0-9]{64}", digest)
            ):
                raise ValueError("Expected a single SHA-256 without alternative digests")
            key = (
                component.attrib["group"],
                component.attrib["name"],
                component.attrib["version"],
                artifact.attrib["name"],
            )
            if not all(key) or key in entries:
                raise ValueError(f"Empty or duplicate Gradle artifact: {key}")
            entries[key] = digest
    if not entries:
        raise ValueError("Empty Gradle verification inventory")
    return entries


def additions(before: bytes, after: bytes) -> dict[Artifact, str]:
    original = inventory(before)
    candidate = inventory(after)
    for key, digest in original.items():
        if candidate.get(key) != digest:
            raise ValueError(f"Removed or changed Gradle checksum: {key}")
    return {key: value for key, value in candidate.items() if key not in original}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    changes = additions(args.original.read_bytes(), args.candidate.read_bytes())
    print(f"New Gradle artifacts requiring review: {len(changes)}")
    for coordinate, digest in sorted(changes.items()):
        print(f"{digest}  {':'.join(coordinate)}")
