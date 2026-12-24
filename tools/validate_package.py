#!/usr/bin/env python3
"""Validate structure, content, checksum, and reproducibility of the mod ZIP."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import struct
import subprocess
import tempfile
import zipfile
import zlib

try:
    from package_mod import ARCHIVE_PREFIX, REPOSITORY_ROOT, TEXT_FILENAMES, TEXT_SUFFIXES, build_archive, live_test_counts, read_version, release_identity
except ImportError:  # Imported as tools.validate_package.
    from tools.package_mod import ARCHIVE_PREFIX, REPOSITORY_ROOT, TEXT_FILENAMES, TEXT_SUFFIXES, build_archive, live_test_counts, read_version, release_identity


REQUIRED_PATHS = {
    "LICENSE",
    "NOTICE",
    "VERSION",
    "lua/ge/extensions/soturineChaosRandomizer.lua",
    "lua/ge/extensions/soturineChaosRandomizer/main.lua",
    "lua/ge/extensions/soturineChaosRandomizer/apiAdapter.lua",
    "lua/ge/extensions/soturineChaosRandomizer/baselineSemantics.lua",
    "lua/ge/extensions/soturineChaosRandomizer/coherentStateGate.lua",
    "lua/ge/extensions/soturineChaosRandomizer/criticalRepair.lua",
    "lua/ge/extensions/soturineChaosRandomizer/engineFluidGuard.lua",
    "lua/ge/extensions/soturineChaosRandomizer/configVerification.lua",
    "lua/ge/extensions/soturineChaosRandomizer/paintVerification.lua",
    "lua/ge/extensions/soturineChaosRandomizer/validator.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNA.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNACompatibility.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNAFingerprint.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNAImport.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNALocks.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNAMutations.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNACompare.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNAGallery.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNAPackage.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNANormalizer.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNARestore.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNASchema.lua",
    "lua/ge/extensions/soturineChaosRandomizer/vehicleDNAStorage.lua",
    "lua/ge/extensions/soturineChaosRandomizer/uiProtocol.lua",
    "lua/ge/extensions/soturineChaosRandomizer/uiCommandRouter.lua",
    "lua/ge/extensions/soturineChaosRandomizer/uiStateProjector.lua",
    "lua/ge/extensions/soturineChaosRandomizer/uiPreferences.lua",
    "lua/vehicle/extensions/soturineChaosRandomizerFluidProbe.lua",
    "ui/modules/apps/soturineChaosRandomizer/app.json",
    "ui/modules/apps/soturineChaosRandomizer/app.vue",
    "ui/modules/apps/soturineChaosRandomizer/styles/app.css",
    "ui/modules/apps/soturineChaosRandomizer/services/commandBridge.js",
    "ui/modules/apps/soturineChaosRandomizer/services/stateProtocol.js",
    "ui/modules/apps/soturineChaosRandomizer/stores/index.js",
    "ui/modules/apps/soturineChaosRandomizer/i18n/en-US.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/pt-BR.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/es-ES.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/de-DE.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/fr-FR.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/pl-PL.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/ru-RU.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/uk-UA.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/cs-CZ.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/sv-SE.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/tr-TR.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/zh-Hans.json",
    "ui/modules/apps/soturineChaosRandomizer/i18n/terminology.js",
    "ui/modules/apps/soturineChaosRandomizer/app.png",
    "ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-1024.png",
    "ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-256.png",
    "ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-64.png",
    "settings/soturineChaosRandomizer/defaults.json",
    "mod_info/SOTURINECHAOSRANDOMIZER/icon.jpg",
    "mod_info/SOTURINECHAOSRANDOMIZER/info.json",
    "locales/translations/en-US/soturineChaosRandomizer.translation.json",
    "locales/translations/pt_BR/soturineChaosRandomizer.translation.json",
    "locales/translations/pt_PT/soturineChaosRandomizer.translation.json",
    "locales/translations/es_ES/soturineChaosRandomizer.translation.json",
    "locales/translations/es_419/soturineChaosRandomizer.translation.json",
    "locales/translations/de_DE/soturineChaosRandomizer.translation.json",
    "locales/translations/fr_FR/soturineChaosRandomizer.translation.json",
    "locales/translations/pl_PL/soturineChaosRandomizer.translation.json",
    "locales/translations/ru_RU/soturineChaosRandomizer.translation.json",
    "locales/translations/zh_Hans/soturineChaosRandomizer.translation.json",
    "locales/translations/zh_Hant/soturineChaosRandomizer.translation.json",
}
REQUIRED_ROOTS = {"lua", "ui", "settings", "locales", "mod_info"}
MOD_CARD_PATH = "mod_info/SOTURINECHAOSRANDOMIZER/info.json"
# Fields only the BeamNG repository may assign.
REPOSITORY_FIELDS = {"resource_id", "resource_version_id", "current_version_id", "tagid", "user_id", "path"}
FORBIDDEN_COMPONENTS = {
    ".git",
    ".github",
    ".idea",
    ".vscode",
    "__pycache__",
    "dist",
    "docs",
    "tests",
    "tools",
}
FORBIDDEN_SUFFIXES = {".log", ".map", ".pyc", ".pyo", ".tmp", ".bak", ".swp"}
FORBIDDEN_RUNTIME_PATHS = {
    "ui/modules/apps/soturineChaosRandomizer/app.js",
    "ui/modules/apps/soturineChaosRandomizer/app.html",
    "ui/modules/apps/soturineChaosRandomizer/app.css",
}
FIXED_TIMESTAMP = (2026, 1, 1, 0, 0, 0)
EXPECTED_FILE_MODE = 0o100644
ICON_PATH = "ui/modules/apps/soturineChaosRandomizer/app.png"
MAX_ICON_WIDTH = 500
MAX_ICON_HEIGHT = 240
MAX_ICON_BYTES = 100_000
VUE_APP_PATH = PurePosixPath("ui/modules/apps/soturineChaosRandomizer")
BRAND_ASSETS = {
    "ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-1024.png": (1024, 1024),
    "ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-256.png": (256, 256),
    "ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-64.png": (64, 64),
}
LEGACY_BRAND_ASSETS = {
    "ui/modules/apps/soturineChaosRandomizer/assets/app-icon.svg",
    "ui/modules/apps/soturineChaosRandomizer/assets/app-icon-250x120.png",
    "ui/modules/apps/soturineChaosRandomizer/assets/fox-mark.svg",
    "ui/modules/apps/soturineChaosRandomizer/assets/fox-mark-24.png",
    "ui/modules/apps/soturineChaosRandomizer/assets/fox-mark-32.png",
    "ui/modules/apps/soturineChaosRandomizer/assets/fox-mark-48.png",
}


class PackageValidationError(ValueError):
    """Raised when a package violates the release layout contract."""


def version_tuple(value: object) -> tuple[int, ...] | None:
    if not isinstance(value, str) or not re.fullmatch(r"\d+(?:\.\d+){1,3}", value):
        return None
    return tuple(int(part) for part in value.split("."))


def validate_compatibility_versions(compatibility: dict) -> None:
    """The native Runtime UI app needs BeamNG 0.39 or newer. The declared
    minimum may rise, but never below that or above the primary target, and
    a tested build can never be older than the minimum."""
    minimum = version_tuple(compatibility.get("minimumBeamNGVersion"))
    target = version_tuple(compatibility.get("primaryBeamNGTarget"))
    if minimum is None or target is None or minimum < (0, 39) or minimum > target:
        raise PackageValidationError("Native Vue package must declare a minimum of BeamNG 0.39+ not above its target")
    for tested in compatibility.get("testedGameVersions", []):
        tested_version = version_tuple(tested)
        if tested_version is None or tested_version < minimum:
            raise PackageValidationError(f"Tested game version is invalid or below the minimum: {tested!r}")


def _validate_member_name(name: str) -> PurePosixPath:
    if not name or "\\" in name or name.startswith("/"):
        raise PackageValidationError(f"Invalid ZIP path: {name!r}")
    path = PurePosixPath(name)
    if path.is_absolute() or any(part in ("", ".", "..") for part in path.parts):
        raise PackageValidationError(f"Unsafe ZIP path: {name!r}")
    if any(part.lower() in FORBIDDEN_COMPONENTS for part in path.parts):
        raise PackageValidationError(f"Development-only path found: {name}")
    if path.suffix.lower() in FORBIDDEN_SUFFIXES:
        raise PackageValidationError(f"Temporary or generated file found: {name}")
    return path


def validate_archive(archive_path: Path, expected_version: str | None = None) -> list[str]:
    archive_path = Path(archive_path)
    if not archive_path.is_file():
        raise PackageValidationError(f"ZIP does not exist: {archive_path}")

    expected_version = expected_version or read_version()
    expected_name = f"{ARCHIVE_PREFIX}{expected_version}.zip"
    if archive_path.name != expected_name:
        raise PackageValidationError(f"ZIP filename must be {expected_name}")

    with zipfile.ZipFile(archive_path, "r") as archive:
        infos = archive.infolist()
        names = [info.filename for info in infos]
        if names != sorted(names):
            raise PackageValidationError("ZIP entries are not in stable path order")
        if len(names) != len(set(names)) or len(names) != len({name.casefold() for name in names}):
            raise PackageValidationError("ZIP contains duplicate or case-colliding paths")

        paths = [_validate_member_name(name) for name in names]
        roots = {path.parts[0] for path in paths}
        missing_roots = REQUIRED_ROOTS - roots
        if missing_roots:
            raise PackageValidationError(f"Missing root content directories: {sorted(missing_roots)}")
        missing_paths = REQUIRED_PATHS - set(names)
        if missing_paths:
            raise PackageValidationError(f"Missing required files: {sorted(missing_paths)}")
        legacy_paths = FORBIDDEN_RUNTIME_PATHS & set(names)
        if legacy_paths:
            raise PackageValidationError(f"Legacy Angular runtime files are forbidden: {sorted(legacy_paths)}")
        legacy_brand = LEGACY_BRAND_ASSETS & set(names)
        if legacy_brand:
            raise PackageValidationError(f"Superseded brand assets are forbidden: {sorted(legacy_brand)}")

        for info in infos:
            mode = info.external_attr >> 16
            if mode and stat.S_ISLNK(mode):
                raise PackageValidationError(f"Symbolic links are not allowed: {info.filename}")
            if info.filename.lower().endswith(".json"):
                try:
                    json.loads(archive.read(info).decode("utf-8"))
                except (UnicodeDecodeError, json.JSONDecodeError) as error:
                    raise PackageValidationError(f"Invalid JSON in {info.filename}: {error}") from error
            if info.date_time != FIXED_TIMESTAMP:
                raise PackageValidationError(f"Non-normalized timestamp in {info.filename}")
            if info.create_system != 3 or mode != EXPECTED_FILE_MODE:
                raise PackageValidationError(f"Non-normalized permissions in {info.filename}")
            path = PurePosixPath(info.filename)
            if path.suffix.lower() in TEXT_SUFFIXES or info.filename in TEXT_FILENAMES:
                data = archive.read(info)
                if b"\r\n" in data or b"\r" in data:
                    raise PackageValidationError(f"Non-normalized text line endings in {info.filename}")

        machine_path = re.compile(rb"(?:[A-Za-z]:\\|/" + rb"Users/|/" + rb"home/)")
        for info in infos:
            if info.filename.lower().endswith((".png", ".jpg")):
                continue
            if machine_path.search(archive.read(info)):
                raise PackageValidationError(f"Machine path found in {info.filename}")

        unsafe_frontend = re.compile(rb"(?:https?://|//cdn\.|\bv-html\b|\beval\s*\(|new\s+Function\s*\()", re.IGNORECASE)
        for info in infos:
            if PurePosixPath(info.filename).suffix.lower() not in {".css", ".js", ".scss", ".vue"}:
                continue
            if unsafe_frontend.search(archive.read(info)):
                raise PackageValidationError(f"Unsafe or remote frontend construct found in {info.filename}")

        manifest = json.loads(archive.read("ui/modules/apps/soturineChaosRandomizer/app.json").decode("utf-8"))
        compatibility = json.loads(archive.read("COMPATIBILITY.json").decode("utf-8"))
        if manifest.get("vue") is not True or manifest.get("version") != expected_version:
            raise PackageValidationError("Native Vue app metadata is inconsistent")
        if compatibility.get("schemaVersion") != 2 or compatibility.get("uiRuntime") != "native-runtime-ui-vue":
            raise PackageValidationError("Compatibility metadata does not declare the native Vue runtime")
        validate_compatibility_versions(compatibility)
        validate_mod_card(json.loads(archive.read(MOD_CARD_PATH).decode("utf-8")), expected_version)

        packaged_version = archive.read("VERSION").decode("utf-8").strip()
        if packaged_version != expected_version:
            raise PackageValidationError(
                f"Packaged VERSION is {packaged_version!r}, expected {expected_version!r}"
            )
        for path, expected_dimensions in BRAND_ASSETS.items():
            data = archive.read(path)
            if png_dimensions(data) != expected_dimensions:
                raise PackageValidationError(f"Brand asset dimensions are invalid: {path}")
            alpha_min, alpha_max = png_alpha_bounds(data)
            if alpha_min != 0 or alpha_max != 255:
                raise PackageValidationError(f"Brand asset requires transparent and opaque pixels: {path}")

    return names


def validate_mod_card(card: dict, expected_version: str) -> None:
    """The card BeamNG's Mod Manager shows. A newer copy wins over an older one by last_update."""
    if card.get("version_string") != expected_version:
        raise PackageValidationError("The mod card version does not match VERSION")
    if any(not isinstance(card.get(key), str) or not card[key] for key in ("title", "tag_line", "username", "text")):
        raise PackageValidationError("The mod card needs a title, description and author")
    if len(card["title"]) > 30 or card.get("icon") != "icon.jpg" or not isinstance(card.get("last_update"), int):
        raise PackageValidationError("The mod card title, picture or date is invalid")
    if REPOSITORY_FIELDS & set(card):
        raise PackageValidationError("The mod card claims an identity only the BeamNG repository assigns")


def png_dimensions(data: bytes) -> tuple[int, int]:
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise PackageValidationError("App icon is not a valid PNG")
    return struct.unpack(">II", data[16:24])


def png_alpha_bounds(data: bytes) -> tuple[int, int]:
    width, height = png_dimensions(data)
    if len(data) < 33 or data[24] != 8 or data[25] != 6 or data[28] != 0:
        raise PackageValidationError("Transparent brand PNG must be non-interlaced 8-bit RGBA")
    offset, compressed = 8, bytearray()
    while offset + 12 <= len(data):
        length = struct.unpack(">I", data[offset:offset + 4])[0]
        chunk_type = data[offset + 4:offset + 8]
        payload_end = offset + 8 + length
        if payload_end + 4 > len(data):
            raise PackageValidationError("Brand PNG chunk is truncated")
        if chunk_type == b"IDAT":
            compressed.extend(data[offset + 8:payload_end])
        offset = payload_end + 4
        if chunk_type == b"IEND":
            break
    try:
        decoded = zlib.decompress(bytes(compressed))
    except zlib.error as error:
        raise PackageValidationError("Brand PNG image data is invalid") from error
    stride, bytes_per_pixel = width * 4, 4
    if len(decoded) != height * (stride + 1):
        raise PackageValidationError("Brand PNG scanline size is invalid")
    previous = bytearray(stride)
    alpha_min, alpha_max = 255, 0
    cursor = 0
    for _ in range(height):
        filter_type = decoded[cursor]
        cursor += 1
        source = decoded[cursor:cursor + stride]
        cursor += stride
        row = bytearray(stride)
        for index, value in enumerate(source):
            left = row[index - bytes_per_pixel] if index >= bytes_per_pixel else 0
            above = previous[index]
            upper_left = previous[index - bytes_per_pixel] if index >= bytes_per_pixel else 0
            if filter_type == 0:
                predictor = 0
            elif filter_type == 1:
                predictor = left
            elif filter_type == 2:
                predictor = above
            elif filter_type == 3:
                predictor = (left + above) // 2
            elif filter_type == 4:
                estimate = left + above - upper_left
                distances = (abs(estimate - left), abs(estimate - above), abs(estimate - upper_left))
                predictor = (left, above, upper_left)[distances.index(min(distances))]
            else:
                raise PackageValidationError("Brand PNG uses an unknown scanline filter")
            row[index] = (value + predictor) & 0xFF
        for alpha in row[3::4]:
            alpha_min, alpha_max = min(alpha_min, alpha), max(alpha_max, alpha)
        previous = row
    return alpha_min, alpha_max


def validate_icon(path: Path) -> tuple[int, int, int]:
    data = path.read_bytes()
    width, height = png_dimensions(data)
    if width > MAX_ICON_WIDTH or height > MAX_ICON_HEIGHT:
        raise PackageValidationError(f"App icon dimensions exceed {MAX_ICON_WIDTH}x{MAX_ICON_HEIGHT}")
    if len(data) > MAX_ICON_BYTES:
        raise PackageValidationError(f"App icon exceeds {MAX_ICON_BYTES} bytes")
    expected_ratio = 1810 / 869
    if abs((width / height) - expected_ratio) > 0.01:
        raise PackageValidationError("App icon aspect ratio changed unexpectedly")
    return width, height, len(data)


def validate_checksum(archive_path: Path) -> None:
    checksum_path = archive_path.with_name(f"{archive_path.name}.sha256")
    if not checksum_path.is_file():
        raise PackageValidationError(f"Checksum does not exist: {checksum_path}")
    expected_line = checksum_path.read_text(encoding="ascii").strip()
    expected_digest, separator, expected_name = expected_line.partition("  ")
    actual_digest = hashlib.sha256(archive_path.read_bytes()).hexdigest()
    if not separator or expected_name != archive_path.name or expected_digest != actual_digest:
        raise PackageValidationError("SHA-256 checksum file does not match the archive")


def validate_reproducible(archive_path: Path, root: Path = REPOSITORY_ROOT) -> None:
    with tempfile.TemporaryDirectory(prefix="scr-package-") as temporary:
        rebuilt = Path(temporary) / archive_path.name
        build_archive(rebuilt, root)
        if rebuilt.read_bytes() != archive_path.read_bytes():
            raise PackageValidationError("Archive is not reproducible from the current inputs")


def validate_extracted_vue_module_graph(archive_path: Path) -> dict[str, object]:
    node = shutil.which("node")
    if not node:
        raise PackageValidationError("Node.js is required for extracted ZIP module graph validation")
    validator = REPOSITORY_ROOT / "tools/validate_vue_module_graph.mjs"
    with tempfile.TemporaryDirectory(prefix="scr-vue-graph-") as temporary:
        extracted = Path(temporary)
        with zipfile.ZipFile(archive_path) as archive:
            archive.extractall(extracted)
        app_root = extracted.joinpath(*VUE_APP_PATH.parts)
        result = subprocess.run(
            [node, str(validator), str(app_root), "--mode=zip", "--json"],
            cwd=REPOSITORY_ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            raise PackageValidationError(
                "Extracted ZIP Vue module graph is invalid:\n" + result.stdout + result.stderr
            )
        try:
            report = json.loads(result.stdout)
        except json.JSONDecodeError as error:
            raise PackageValidationError("Vue module graph validator returned invalid JSON") from error
        if any(report.get(field) != 0 for field in (
            "directoryImports", "missingModules", "caseMismatches", "zipMissingModules",
            "cycles", "namedExportErrors",
        )):
            raise PackageValidationError("Extracted ZIP Vue module graph reported unresolved entries")
        return report


def validate_extracted_vue_style_graph(archive_path: Path) -> dict[str, object]:
    node = shutil.which("node")
    if not node:
        raise PackageValidationError("Node.js is required for extracted ZIP style graph validation")
    validator = REPOSITORY_ROOT / "tools/validate_vue_style_graph.mjs"
    with tempfile.TemporaryDirectory(prefix="scr-vue-styles-") as temporary:
        extracted = Path(temporary)
        with zipfile.ZipFile(archive_path) as archive:
            archive.extractall(extracted)
        app_root = extracted.joinpath(*VUE_APP_PATH.parts)
        result = subprocess.run(
            [node, str(validator), str(app_root), "--mode=zip", "--json"],
            cwd=REPOSITORY_ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            raise PackageValidationError(
                "Extracted ZIP Vue style graph is invalid:\n" + result.stdout + result.stderr
            )
        try:
            report = json.loads(result.stdout)
        except json.JSONDecodeError as error:
            raise PackageValidationError("Vue style graph validator returned invalid JSON") from error
        if any(report.get(field) != 0 for field in (
            "missingStyles", "missingAssets", "caseMismatches", "remoteReferences",
            "rawScssRuntimePaths", "emptyCssFiles", "sourceMapReferences",
            "criticalRuleFailures", "zipMissingStyles", "zipMissingAssets",
        )):
            raise PackageValidationError("Extracted ZIP Vue style graph reported invalid entries")
        if report.get("runtimeCssFiles", 0) < 1:
            raise PackageValidationError("Extracted ZIP has no reachable Runtime UI CSS")
        return report


def validate_release_manifest(
    archive_path: Path, root: Path = REPOSITORY_ROOT,
) -> dict[str, object]:
    manifest_path = archive_path.with_name(f"{archive_path.stem}.manifest.json")
    if not manifest_path.is_file():
        raise PackageValidationError(f"Release manifest does not exist: {manifest_path}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    expected_digest = hashlib.sha256(archive_path.read_bytes()).hexdigest()
    with zipfile.ZipFile(archive_path) as archive:
        expected_entries = len(archive.infolist())
    identity = release_identity(read_version(root))
    expected = {
        "version": read_version(root),
        "tag": identity["tag"],
        "releaseStage": identity["releaseStage"],
        "publicationAllowed": identity["publicationAllowed"],
        "releaseStatus": identity["releaseStatus"],
        "prerelease": identity["prerelease"],
        "filename": archive_path.name,
        "bytes": archive_path.stat().st_size,
        "entries": expected_entries,
        "sha256": expected_digest,
    }
    for key, value in expected.items():
        if manifest.get(key) != value:
            raise PackageValidationError(f"Release manifest {key} does not match the ZIP")
    if manifest.get("manifestVersion") != 4:
        raise PackageValidationError("Release manifest version must be 4")
    # Any branch may be packaged and verified; only the release gate requires main.
    if not isinstance(manifest.get("branch"), str) or not manifest["branch"]:
        raise PackageValidationError("Release manifest branch is missing")
    automated, live = manifest.get("automatedValidation"), manifest.get("liveValidation")
    if not isinstance(automated, dict) or automated.get("commit") != manifest.get("commit"):
        raise PackageValidationError("Release manifest automated validation is not bound to its commit")
    if not isinstance(live, dict):
        raise PackageValidationError("Release manifest live validation summary is missing")
    documented = live_test_counts(root)
    for key, status in (("executed", "Executed"), ("passed", "Passed"), ("failed", "Failed"),
                        ("pending", "Pending"), ("blocked", "Blocked")):
        if live.get(key) != documented[status]:
            raise PackageValidationError(f"Release manifest live {key} count does not match LIVE_RESULTS")
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, nargs="?", help="ZIP to validate")
    parser.add_argument("--no-reproducibility-check", action="store_true")
    args = parser.parse_args()

    version = read_version()
    archive = args.archive or REPOSITORY_ROOT / "dist" / f"{ARCHIVE_PREFIX}{version}.zip"
    names = validate_archive(archive, version)
    graph = validate_extracted_vue_module_graph(archive)
    styles = validate_extracted_vue_style_graph(archive)
    icon = validate_icon(REPOSITORY_ROOT / ICON_PATH)
    validate_checksum(archive)
    manifest = validate_release_manifest(archive)
    if not args.no_reproducibility_check:
        validate_reproducible(archive)

    print(f"Validated {archive}")
    print(f"Icon: {icon[0]}x{icon[1]}, {icon[2]} bytes")
    print(f"Entries ({len(names)}):")
    for name in names:
        print(f"  {name}")
    print(f"Manifest commit: {manifest['commit']}")
    print(
        "Extracted ZIP Vue module graph: "
        f"{graph['filesScanned']} files, {graph['importsScanned']} imports, "
        f"{graph['zipMissingModules']} missing"
    )
    print(
        "Extracted ZIP Vue style graph: "
        f"{styles['runtimeCssFiles']} Runtime CSS files, {styles['assetReferences']} assets, "
        f"{styles['zipMissingStyles']} missing styles, {styles['zipMissingAssets']} missing assets"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
