"""Read-only release APK packaging checks; never install or execute the package."""

from __future__ import annotations

import argparse
import re
import struct
import subprocess
import sys
import zipfile
from pathlib import Path

ABI_MACHINES = {"armeabi-v7a": (1, 40), "arm64-v8a": (2, 183), "x86_64": (2, 62)}
REQUIRED_LIBRARIES = {"libapp.so", "libflutter.so", "libvoidline_android.so"}
RELEASE_PACKAGE = "io.github.kismetpro.voidline"


def verify_no_dependency_info(apk: Path, central_directory: int) -> None:
    """Reject AGP's opaque dependency block before verifying the APK signature."""
    if central_directory < 24:
        return
    with apk.open("rb") as source:
        source.seek(central_directory - 24)
        footer = source.read(24)
        if footer[8:] != b"APK Sig Block 42":
            return
        size = struct.unpack_from("<Q", footer)[0]
        start = central_directory - size - 8
        if size < 24 or start < 0:
            raise ValueError("Invalid APK signing block size")
        source.seek(start)
        if source.read(8) != footer[:8]:
            raise ValueError("APK signing block sizes disagree")
        position, end, count = start + 8, central_directory - 24, 0
        while position < end:
            count += 1
            if count > 64 or end - position < 12:
                raise ValueError("Invalid APK signing block entries")
            source.seek(position)
            length, block_id = struct.unpack("<QI", source.read(12))
            if length < 4 or length > end - position - 8:
                raise ValueError("Invalid APK signing block entry length")
            # AGP's encrypted dependency information, not a cryptographic signature.
            if block_id == 0x504B4453:
                raise ValueError("APK contains DependencyInfoBlock (0x504b4453)")
            position += 8 + length


def verify_elf(data: bytes, abi: str) -> None:
    """Check machine, load alignment and absence of shipped DWARF sections."""
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[5:7] != b"\x01\x01":
        raise ValueError("Invalid little-endian ELF header")
    elf_class, machine = ABI_MACHINES[abi]
    if data[4] != elf_class:
        raise ValueError(f"Wrong ELF class for {abi}")
    header_format = "<HHIIIIIHHHHHH" if elf_class == 1 else "<HHIQQQIHHHHHH"
    header = struct.unpack_from(header_format, data, 16)
    if header[1] != machine or header[0] != 3:
        raise ValueError(f"Wrong ELF machine or shared-object type for {abi}")
    program_offset, section_offset = header[4:6]
    program_stride, program_count, section_stride, section_count, names_index = header[8:13]
    program_format = "<IIIIIIII" if elf_class == 1 else "<IIQQQQQQ"
    section_format = "<IIIIIIIIII" if elf_class == 1 else "<IIQQQQIIQQ"
    for offset, stride, count, layout in (
        (program_offset, program_stride, program_count, program_format),
        (section_offset, section_stride, section_count, section_format),
    ):
        if not count or stride < struct.calcsize(layout) or offset + stride * count > len(data):
            raise ValueError("Invalid ELF table bounds")
    loads = 0
    for index in range(program_count):
        program = struct.unpack_from(program_format, data, program_offset + index * program_stride)
        if program[0] != 1:  # PT_LOAD
            continue
        loads += 1
        offset, address = program[1:3] if elf_class == 1 else program[2:4]
        file_size, memory_size = program[4:6] if elf_class == 1 else program[5:7]
        alignment = program[7]
        minimum = 4096 if elf_class == 1 else 16384
        if (
            alignment < minimum
            or alignment & (alignment - 1)
            or offset % alignment != address % alignment
            or file_size > memory_size
            or offset + file_size > len(data)
        ):
            raise ValueError(f"Invalid ELF LOAD bounds/alignment for {abi}")
    if not loads or names_index >= section_count:
        raise ValueError("Missing ELF LOAD or section-name table")
    sections = [
        struct.unpack_from(section_format, data, section_offset + index * section_stride)
        for index in range(section_count)
    ]
    strings = sections[names_index]
    if strings[1] != 3 or strings[4] + strings[5] > len(data):
        raise ValueError("Invalid ELF section-name data")
    names = data[strings[4] : strings[4] + strings[5]]
    for section in sections:
        if section[0] >= len(names):
            raise ValueError("Invalid ELF section name")
        end = names.find(b"\0", section[0])
        if end < 0:
            raise ValueError("Unterminated ELF section name")
        name = names[section[0] : end]
        if name.startswith((b".debug_", b".zdebug_")) and section[5]:
            raise ValueError("APK contains nonempty ELF debug information")


def verify_zip(apk: Path, expected_abis: set[str]) -> None:
    if not expected_abis or not expected_abis <= ABI_MACHINES.keys():
        raise ValueError("Unsupported expected ABI set")
    with zipfile.ZipFile(apk) as package:
        entries = package.infolist()
        names = [entry.filename for entry in entries]
        if len(names) != len(set(names)):
            raise ValueError("Duplicate APK entries")
        libraries: dict[str, set[str]] = {}
        for entry in entries:
            name = entry.filename
            if re.search(r"(^|/)kernel_blob\.bin$|\.symbols$|(^|/)libVkLayer[^/]*\.so$", name):
                raise ValueError(f"Forbidden APK debug payload: {name}")
            if not name.startswith("lib/") or entry.is_dir():
                continue
            match = re.fullmatch(r"lib/([^/]+)/([^/]+\.so)", name)
            if not match or match[1] not in expected_abis:
                raise ValueError(f"Unexpected native payload: {name}")
            if entry.compress_type != zipfile.ZIP_DEFLATED or entry.flag_bits & 1:
                raise ValueError(f"Native library must be deflated and unencrypted: {name}")
            verify_elf(package.read(entry), match[1])
            libraries.setdefault(match[1], set()).add(match[2])
        if libraries.keys() != expected_abis or any(
            not REQUIRED_LIBRARIES <= names for names in libraries.values()
        ):
            raise ValueError("APK ABI set or required native libraries mismatch")
        verify_no_dependency_info(apk, package.start_dir)


def verify_manifest(text: str, expected_version_code: int) -> None:
    """Check the release identity and version on the manifest and native libs on application."""
    if not 1 <= expected_version_code <= 2**31 - 1:
        raise ValueError("Expected APK versionCode must be a positive 32-bit integer")
    manifest_indent: int | None = None
    manifests = 0
    packages: list[str] = []
    version_codes: list[int] = []
    application_indent: int | None = None
    values: list[str] = []
    applications = 0
    for line in text.splitlines():
        indent = len(line) - len(line.lstrip())
        if line.lstrip().startswith("E:"):
            if manifest_indent is not None and indent <= manifest_indent:
                manifest_indent = None
            if re.match(r"\s*E: manifest(?:\s|$)", line):
                manifest_indent = indent
                manifests += 1
            if application_indent is not None and indent <= application_indent:
                application_indent = None
            if re.match(r"\s*E: application(?:\s|$)", line):
                application_indent = indent
                applications += 1
        if manifest_indent is not None and indent == manifest_indent + 2:
            if line.lstrip().startswith("A: package="):
                packages.append(line.strip().removeprefix("A: package="))
            attribute = re.fullmatch(
                r"\s*A: (?:android|http://schemas\.android\.com/apk/res/android):"
                r"versionCode(?:\(0x[0-9a-fA-F]+\))?=(.*)",
                line,
            )
            if attribute:
                match = re.fullmatch(
                    r"(?:(?:\(type 0x10\))?(0x[0-9a-fA-F]+)|([0-9]+))",
                    attribute[1].strip(),
                )
                if not match:
                    raise ValueError("Invalid APK manifest versionCode")
                version_codes.append(int(match[1], 16) if match[1] else int(match[2]))
        if application_indent is not None and indent == application_indent + 2:
            match = re.fullmatch(
                r"\s*A: (?:android|http://schemas\.android\.com/apk/res/android):"
                r"extractNativeLibs(?:\(0x[0-9a-fA-F]+\))?="
                r"(true|false|\(type 0x12\)0x[0-9a-fA-F]+)\s*",
                line,
            )
            if match:
                values.append(match[1].lower())
    if applications != 1 or len(values) != 1 or values[0] not in ("true", "(type 0x12)0xffffffff"):
        raise ValueError("Release application must set extractNativeLibs=true exactly once")
    if manifests != 1 or version_codes != [expected_version_code]:
        raise ValueError(
            f"APK manifest must set versionCode={expected_version_code} exactly once, "
            f"found {version_codes} in {manifests} manifest(s)"
        )
    # aapt2 may also print the original string alongside the compiled value.
    package = f'"{RELEASE_PACKAGE}"'
    if packages not in ([package], [f"{package} (Raw: {package})"]):
        raise ValueError(f"APK manifest must declare package {RELEASE_PACKAGE} exactly once")


def verify(
    apk: Path, expected_abis: set[str], aapt2: Path, zipalign: Path, expected_version_code: int
) -> None:
    verify_zip(apk, expected_abis)
    # Explicit pinned SDK tool paths and argument arrays; no shell or package execution.
    manifest = subprocess.run(  # noqa: S603 - maintainer-supplied SDK executable, fixed arguments.
        [
            str(aapt2.resolve(strict=True)),
            "dump",
            "xmltree",
            str(apk.resolve()),
            "--file",
            "AndroidManifest.xml",
        ],
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=120,
    )
    verify_manifest(manifest.stdout, expected_version_code)
    subprocess.run(  # noqa: S603 - pinned zipalign only inspects the APK (-c).
        [str(zipalign.resolve(strict=True)), "-c", "-P", "16", "4", str(apk.resolve())],
        check=True,
        capture_output=True,
        text=True,
        timeout=120,
    )


def verify_signer(output: str, expected: str) -> None:
    """Match the sole APK signing certificate, never a public key or source stamp."""
    if not re.fullmatch(r"[0-9a-fA-F]{64}", expected):
        raise ValueError("Expected signer must be a SHA-256 certificate fingerprint")
    lines = output.splitlines()
    counts = [line for line in lines if line.startswith("Number of signers:")]
    if counts != ["Number of signers: 1"]:
        raise ValueError("Expected exactly one APK signer")
    # Build Tools 37 labels the signature scheme instead of numbering the signer.
    certificates = [line for line in lines if "certificate SHA-256 digest:" in line]
    if len(certificates) != 1:
        raise ValueError("Expected exactly one APK signing certificate digest")
    match = re.fullmatch(
        r"(?:Signer #1|V2 Signer:) certificate SHA-256 digest: ([0-9a-fA-F]{64})",
        certificates[0],
    )
    if not match:
        raise ValueError("Unrecognized apksigner certificate output")
    if match[1].lower() != expected.lower():
        raise ValueError("APK signing certificate differs from the expected SHA-256 fingerprint")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--abis", nargs="+", choices=sorted(ABI_MACHINES), required=True)
    parser.add_argument("--aapt2", type=Path, required=True)
    parser.add_argument("--zipalign", type=Path, required=True)
    parser.add_argument("--version-code", type=int, required=True)
    parser.add_argument("--apksigner", type=Path, required=True)
    parser.add_argument("--signer-sha256", required=True)
    args = parser.parse_args()
    try:
        verify(args.apk, set(args.abis), args.aapt2, args.zipalign, args.version_code)
        result = subprocess.run(  # noqa: S603 - pinned SDK verifier, no shell or APK execution.
            [
                str(args.apksigner.resolve(strict=True)),
                "verify",
                "--verbose",
                "--print-certs",
                str(args.apk.resolve()),
            ],
            check=True,
            stdout=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            timeout=120,
        )
        verify_signer(result.stdout, args.signer_sha256)
    except (
        OSError,
        ValueError,
        struct.error,
        zipfile.BadZipFile,
        subprocess.SubprocessError,
    ) as error:
        print(f"APK validation failed for {args.apk.name}: {error}", file=sys.stderr)
        return 1
    print(f"APK_SIGNER_OK={args.apk.name}/{args.signer_sha256.lower()}")
    print(f"APK_PACKAGING_OK={args.apk.name}/{','.join(sorted(args.abis))}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
