#!/usr/bin/env python3
"""Strict PNG comparison for Manager's 2x offscreen visual review.

This script is authored but must only be executed by Manager. Requires Pillow
and numpy. No screenshot capture, image beautification, tolerance, registration,
mask, color transform, original-image modification, GUI, build or git operation.

Required:
  --reference DIRECTORY --candidate DIRECTORY --output NEW_OR_EMPTY_DIRECTORY

Default mapping is the union of same relative PNG filenames in both directories.
Optional --mapping accepts a JSON file path or inline JSON:
  {"notes-light": {"reference": "notes-light@2x.png",
                   "candidate": "notes-light.png",
                   "logical_size": [1280, 800]}}
A simple {"reference.png": "candidate.png"} map and a list of named mapping
objects are also accepted. --logical-size WIDTHxHEIGHT sets a common logical
size; per-pair logical_size overrides it. Physical dimensions must be exactly
2 * the declared logical dimensions. Even PNG dimensions or DPI metadata alone
are not accepted as proof of 2x capture.

All full-resolution outputs retain source pixels at native size. Optional
--contact-sheet creates separate, explicitly downscaled previews only.
Only exact RGBA8 pixel equality, matching dimensions, verified declared 2x
dimensions, matching color metadata and no input/artifact issues can receive
PIXEL_IDENTICAL. Every other result is REVIEW_DIFFERENCE. This is a strict data
comparison, not a perceptual score or a claim that UI behavior is equivalent.

Exit: 0 all pairs PIXEL_IDENTICAL and complete coverage;
      1 at least one REVIEW_DIFFERENCE or unmapped PNG;
      2 setup/dependency/report failure.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path, PurePosixPath
import re
import struct
import sys
import time
import warnings
from datetime import datetime, timezone
from typing import Any

Image: Any = None
ImageDraw: Any = None
PngInfo: Any = None
np: Any = None

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
CHANNEL_NAMES = ("R", "G", "B", "A")
PROTECTED_OUTPUT_ROOTS = (
    Path("/Users/djf/develop/CS/Aexus-Notes"),
    Path("/Applications"),
)


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def json_text(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2, allow_nan=False)


def sha256_file(path: Path) -> str:
    result = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def add_issue(issues: list[dict[str, Any]], code: str, message: str, **details: Any) -> None:
    issues.append({"code": code, "message": message, **details})


def is_within(path: Path, root: Path) -> bool:
    return path == root or root in path.parents


def parse_logical_size(value: Any) -> tuple[float, float]:
    if isinstance(value, str):
        values = re.split(r"[xX\u00d7]", value.strip())
    elif isinstance(value, (list, tuple)):
        values = list(value)
    else:
        raise ValueError("logical_size must be [width,height] or WIDTHxHEIGHT")
    if len(values) != 2 or any(isinstance(item, bool) for item in values):
        raise ValueError("logical_size must contain exactly two positive numbers")
    try:
        size = tuple(float(item) for item in values)
    except (TypeError, ValueError) as error:
        raise ValueError("logical_size contains a non-numeric value") from error
    for item in size:
        if not math.isfinite(item) or item <= 0 or not (item * 2).is_integer():
            raise ValueError("Logical dimensions must be positive and yield integer 2x pixels")
    return size[0], size[1]


def safe_relative(value: Any) -> str:
    if not isinstance(value, str) or not value.strip():
        raise ValueError("Each image path must be a nonempty relative PNG filename")
    relative = PurePosixPath(value.replace("\\", "/"))
    if relative.is_absolute() or ".." in relative.parts or str(relative) == ".":
        raise ValueError("Mapping paths must remain inside their declared input directory")
    if relative.suffix.lower() != ".png":
        raise ValueError("Only PNG image mappings are supported: " + value)
    return relative.as_posix()


def input_path(root: Path, relative: str) -> Path:
    path = (root / relative).resolve()
    if not is_within(path, root):
        raise ValueError("Input symlink/path escapes its declared directory: " + relative)
    return path


def discover_pngs(root: Path) -> list[str]:
    # Directory traversal is read-only. Symlinked files are validated before use.
    paths: list[str] = []
    for path in root.rglob("*"):
        if path.suffix.lower() == ".png" and (path.is_file() or path.is_symlink()):
            paths.append(path.relative_to(root).as_posix())
    return sorted(paths)


def unique_json_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("Duplicate JSON key would hide a mapping: " + key)
        result[key] = value
    return result


def reject_json_constant(value: str) -> None:
    raise ValueError("Non-finite JSON value: " + value)


def read_mapping(
    raw: str | None,
    reference_names: list[str],
    candidate_names: list[str],
    common_logical_size: tuple[float, float] | None,
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    if raw is None:
        pairs = [{"name": name, "reference": name, "candidate": name,
                  "logical_size": common_logical_size}
                 for name in sorted(set(reference_names) | set(candidate_names))]
        return pairs, {"kind": "same_relative_filename_union", "source": None}
    stripped = raw.lstrip()
    if stripped.startswith("{") or stripped.startswith("["):
        source_text = raw
        source = {"kind": "inline_json", "source": None}
    else:
        path = Path(raw).expanduser().resolve(strict=True)
        source_text = path.read_text(encoding="utf-8")
        source = {"kind": "json_file", "source": str(path)}
    source["sha256"] = hashlib.sha256(source_text.encode("utf-8")).hexdigest()
    data = json.loads(source_text, object_pairs_hook=unique_json_object,
                      parse_constant=reject_json_constant)
    items: list[dict[str, Any]] = []
    if isinstance(data, dict) and set(data) == {"pairs"}:
        data = data["pairs"]
    if isinstance(data, dict):
        for name, value in data.items():
            if isinstance(value, str):
                items.append({"name": name, "reference": name, "candidate": value})
            elif isinstance(value, dict):
                if "name" in value and value["name"] != name:
                    raise ValueError("Mapping name disagrees with its object key: " + name)
                items.append({**value, "name": name})
            else:
                raise ValueError("Mapping values must be candidate filenames or mapping objects")
    elif isinstance(data, list):
        for item in data:
            if not isinstance(item, dict):
                raise ValueError("Every mapping array entry must be an object")
            items.append(dict(item))
    else:
        raise ValueError("--mapping must be a JSON object or list")
    pairs = []
    names: set[str] = set()
    for item in items:
        unexpected = set(item) - {"name", "reference", "candidate", "logical_size"}
        if unexpected:
            raise ValueError("Unsupported mapping fields (masks are not supported): " +
                             ", ".join(sorted(unexpected)))
        if "reference" not in item or "candidate" not in item:
            raise ValueError("Mapping entries require reference and candidate")
        reference, candidate = safe_relative(item["reference"]), safe_relative(item["candidate"])
        name = item.get("name", reference)
        if not isinstance(name, str) or not name.strip() or name in names:
            raise ValueError("Mapping names must be nonempty and unique")
        names.add(name)
        logical = (parse_logical_size(item["logical_size"]) if "logical_size" in item
                   else common_logical_size)
        pairs.append({"name": name, "reference": reference, "candidate": candidate,
                      "logical_size": logical})
    return pairs, source


def prepare_paths(args: argparse.Namespace) -> tuple[Path, Path, Path]:
    reference = Path(args.reference).expanduser().resolve(strict=True)
    candidate = Path(args.candidate).expanduser().resolve(strict=True)
    if not reference.is_dir() or not candidate.is_dir():
        raise ValueError("--reference and --candidate must be existing directories")
    if is_within(reference, candidate) or is_within(candidate, reference):
        raise ValueError("Input directories must be distinct and must not contain each other")
    unresolved_output = Path(args.output).expanduser()
    if unresolved_output.is_symlink():
        raise ValueError("--output itself must not be a symbolic link")
    output = unresolved_output.resolve()
    if output == Path("/") or output == Path.home().resolve():
        raise ValueError("Refusing root/home as an output directory")
    for protected in PROTECTED_OUTPUT_ROOTS:
        if is_within(output, protected.resolve()):
            raise ValueError("Refusing to write in the protected original repository/app location")
    for root in (reference, candidate):
        if is_within(output, root) or is_within(root, output):
            raise ValueError("Output must be outside and must not contain either input directory")
    if output.exists():
        if not output.is_dir() or any(output.iterdir()):
            raise ValueError("--output must be new or empty; this script never deletes/overwrites old work")
    else:
        output.mkdir(parents=True, exist_ok=False)
    return reference, candidate, output


def dependency_setup() -> dict[str, str]:
    global Image, ImageDraw, PngInfo, np
    import PIL
    from PIL import Image as pillow_image, ImageDraw as pillow_draw
    from PIL.PngImagePlugin import PngInfo as png_info_class
    import numpy as numpy_module
    Image, ImageDraw, PngInfo, np = pillow_image, pillow_draw, png_info_class, numpy_module
    return {"python": sys.version.split()[0], "Pillow": PIL.__version__, "numpy": np.__version__}


def png_header(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        raw = handle.read(33)
    if len(raw) != 33 or raw[:8] != PNG_SIGNATURE or raw[12:16] != b"IHDR":
        raise ValueError("Input does not have a valid PNG IHDR header")
    if struct.unpack(">I", raw[8:12])[0] != 13:
        raise ValueError("Invalid PNG IHDR length")
    width, height, depth, color_type, compression, filtering, interlace = struct.unpack(
        ">IIBBBBB", raw[16:29])
    if width <= 0 or height <= 0:
        raise ValueError("PNG dimensions must be positive")
    return {"width": width, "height": height, "bit_depth": depth,
            "color_type": color_type, "compression": compression,
            "filter_method": filtering, "interlace": interlace}


def load_png(path: Path, role: str) -> tuple[Any, dict[str, Any], list[dict[str, Any]], bytes | None]:
    metadata: dict[str, Any] = {"path": str(path)}
    issues: list[dict[str, Any]] = []
    icc_profile = None
    try:
        if not path.exists():
            add_issue(issues, "missing_" + role, "Mapped PNG does not exist")
            return None, metadata, issues, None
        if not path.is_file():
            raise ValueError("Mapped path is not a regular file")
        before = path.stat()
        metadata.update(file_size=before.st_size, mtime_ns=before.st_mtime_ns,
                        sha256=sha256_file(path), png=png_header(path))
        depth = metadata["png"]["bit_depth"]
        if depth not in {1, 2, 4, 8}:
            # Pillow may silently reduce 16-bit RGB(A) PNGs to eight bits. Never
            # compare that lossy conversion and call it exact.
            raise ValueError("Unsupported bit depth for lossless RGBA8 comparison: " + str(depth))
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(path) as check:
                if check.format != "PNG":
                    raise ValueError("Pillow did not identify the image as PNG")
                check.verify()
            with Image.open(path) as original:
                if getattr(original, "n_frames", 1) != 1:
                    raise ValueError("Animated/multiframe PNG is not a single visual-audit screenshot")
                original.load()
                metadata["mode"] = original.mode
                metadata["physical_size"] = list(original.size)
                metadata["dpi_informational_only"] = list(original.info.get("dpi", []))
                icc_profile = original.info.get("icc_profile")
                if icc_profile is not None and not isinstance(icc_profile, bytes):
                    raise ValueError("Unexpected ICC profile representation")
                metadata["color_metadata"] = {
                    "icc_profile_sha256": (hashlib.sha256(icc_profile).hexdigest()
                                           if icc_profile is not None else None),
                    "gamma": original.info.get("gamma"),
                    "srgb_rendering_intent": original.info.get("srgb"),
                    "chromaticity": original.info.get("chromaticity"),
                }
                rgba = original.convert("RGBA")
        after = path.stat()
        if (before.st_mtime_ns, before.st_size) != (after.st_mtime_ns, after.st_size):
            add_issue(issues, "input_changed_during_read", "Input changed while it was being inspected")
        if list(rgba.size) != [metadata["png"]["width"], metadata["png"]["height"]]:
            raise ValueError("Decoded size disagrees with PNG IHDR")
        metadata["comparison_pixel_format"] = "RGBA8, unpremultiplied, no color transform"
        return rgba, metadata, issues, icc_profile
    except Exception as error:
        add_issue(issues, "unreadable_" + role, str(error), error_type=type(error).__name__)
        return None, metadata, issues, icc_profile


def scale_check(metadata: dict[str, Any], logical_size: tuple[float, float] | None) -> dict[str, Any]:
    physical = metadata.get("physical_size")
    if physical is None:
        return {"status": "UNVERIFIED_2X", "reason": "Input PNG could not be decoded"}
    if logical_size is None:
        return {
            "status": "UNVERIFIED_2X", "physical_size": physical,
            "reason": "Supply --logical-size or mapping.logical_size; even dimensions/DPI do not prove 2x",
        }
    expected = [int(value * 2) for value in logical_size]
    return {
        "status": "VERIFIED_2X" if physical == expected else "INVALID_2X_DIMENSIONS",
        "evidence": "explicitly_declared_logical_size",
        "logical_size": list(logical_size), "expected_physical_size": expected,
        "actual_physical_size": physical, "declared_scale": 2,
    }


def pixel_metrics(delta: Any) -> dict[str, Any]:
    height, width, channels = delta.shape
    sample_count = height * width * channels
    histogram = np.bincount(delta.reshape(-1), minlength=256).astype(np.float64)
    values = np.arange(256, dtype=np.float64)
    channel_count = int(np.count_nonzero(delta))
    different_pixels = np.any(delta != 0, axis=2)
    pixel_count = int(np.count_nonzero(different_pixels))
    bbox = None
    if pixel_count:
        xs = np.flatnonzero(np.any(different_pixels, axis=0))
        ys = np.flatnonzero(np.any(different_pixels, axis=1))
        bbox = [int(xs[0]), int(ys[0]), int(xs[-1] - xs[0] + 1), int(ys[-1] - ys[0] + 1)]
    per_channel: dict[str, Any] = {}
    for index, name in enumerate(CHANNEL_NAMES):
        channel = delta[:, :, index]
        counts = np.bincount(channel.reshape(-1), minlength=256).astype(np.float64)
        mismatched = int(np.count_nonzero(channel))
        per_channel[name] = {
            "MAE": float(np.dot(counts, values) / (height * width)),
            "RMSE": float(math.sqrt(np.dot(counts, values * values) / (height * width))),
            "max_abs_difference": int(np.max(channel)),
            "mismatched_pixels": mismatched,
            "mismatch_ratio": mismatched / (height * width),
        }
    return {
        "width": width, "height": height, "channels": 4, "samples": sample_count,
        "MAE": float(np.dot(histogram, values) / sample_count),
        "RMSE": float(math.sqrt(np.dot(histogram, values * values) / sample_count)),
        "max_abs_difference": int(np.max(delta)),
        "mismatched_channels": channel_count,
        "channel_mismatch_ratio": channel_count / sample_count,
        "mismatched_pixels": pixel_count, "pixel_mismatch_ratio": pixel_count / (height * width),
        "mismatch_bbox_xywh": bbox, "per_channel": per_channel,
        "all_channels_including_transparent_rgb_counted": True,
        "pixel_tolerance": 0, "masked_pixels": 0,
    }


def output_prefix(index: int, pair: dict[str, Any]) -> str:
    safe_name = re.sub(r"[^A-Za-z0-9_-]+", "_", pair["name"]).strip("_")[:64] or "screen"
    identity = pair["name"] + "\n" + pair["reference"] + "\n" + pair["candidate"]
    suffix = hashlib.sha256(identity.encode("utf-8")).hexdigest()[:10]
    return "%03d_%s_%s" % (index, safe_name, suffix)


def compare_pair(
    index: int, pair: dict[str, Any], reference: Path, candidate: Path, output: Path,
) -> dict[str, Any]:
    started = time.monotonic()
    result: dict[str, Any] = {
        "index": index, "name": pair["name"], "status": "REVIEW_DIFFERENCE",
        "reference_relative_path": pair["reference"],
        "candidate_relative_path": pair["candidate"],
        "issues": [], "exact_pixel_equal": None, "full_image_metrics": None,
        "overlap_metrics": None, "artifacts": {},
        "masking": {"enabled": False, "masks": [], "masked_pixels": 0},
    }
    issues = result["issues"]
    try:
        ref_path = input_path(reference, pair["reference"])
        cand_path = input_path(candidate, pair["candidate"])
        if ref_path.exists() and cand_path.exists() and ref_path.samefile(cand_path):
            add_issue(issues, "same_input_file",
                      "Reference/candidate resolve to the same file; independent evidence is missing")
        ref_image, ref_meta, ref_issues, ref_icc = load_png(ref_path, "reference")
        cand_image, cand_meta, cand_issues, cand_icc = load_png(cand_path, "candidate")
        result["reference"], result["candidate"] = ref_meta, cand_meta
        issues.extend(ref_issues)
        issues.extend(cand_issues)
        result["scale_2x"] = {
            "reference": scale_check(ref_meta, pair["logical_size"]),
            "candidate": scale_check(cand_meta, pair["logical_size"]),
        }
        for role, check in result["scale_2x"].items():
            if check["status"] != "VERIFIED_2X":
                add_issue(issues, check["status"].lower(), role + " 2x dimensions are not verified",
                          role=role, scale_check=check)
        if ref_image is None or cand_image is None:
            result["comparison_scope"] = "unavailable_due_to_missing_or_unreadable_input"
            return result
        rw, rh = ref_image.size
        cw, ch = cand_image.size
        equal_size = ref_image.size == cand_image.size
        result["dimensions_match"] = equal_size
        if not equal_size:
            add_issue(issues, "dimension_mismatch", "Inputs have different native pixel dimensions",
                      reference_size=[rw, rh], candidate_size=[cw, ch])
        color_matches = ref_meta["color_metadata"] == cand_meta["color_metadata"]
        result["color_metadata_matches"] = color_matches
        if not color_matches:
            add_issue(issues, "color_metadata_mismatch",
                      "Raw pixels are compared without transforming differing color metadata")
        prefix = output_prefix(index, pair)
        composite = Image.new("RGBA", (rw + cw, max(rh, ch)), (0, 0, 0, 0))
        # No alpha mask argument: paste copies all source RGBA bytes without blending.
        composite.paste(ref_image, (0, 0))
        composite.paste(cand_image, (rw, 0))
        side_path = output / (prefix + "__side_by_side_FULL_NATIVE.png")
        options: dict[str, Any] = {}
        if ref_icc is not None and ref_icc == cand_icc:
            options["icc_profile"] = ref_icc
        retained_color_chunks: list[str] = []
        if color_matches:
            color = ref_meta["color_metadata"]
            png_info = PngInfo()
            if color["gamma"] is not None:
                png_info.add(b"gAMA", struct.pack(">I", round(color["gamma"] * 100000)))
                retained_color_chunks.append("gAMA")
            if color["srgb_rendering_intent"] is not None:
                png_info.add(b"sRGB", bytes([color["srgb_rendering_intent"]]))
                retained_color_chunks.append("sRGB")
            if color["chromaticity"] is not None:
                png_info.add(b"cHRM", struct.pack(
                    ">8I", *(round(value * 100000) for value in color["chromaticity"])))
                retained_color_chunks.append("cHRM")
            if retained_color_chunks:
                options["pnginfo"] = png_info
        composite.save(side_path, format="PNG", **options)
        result["artifacts"]["side_by_side_full_native"] = {
            "path": str(side_path), "size": [rw + cw, max(rh, ch)],
            "reference_bounds_xywh": [0, 0, rw, rh],
            "candidate_bounds_xywh": [rw, 0, cw, ch],
            "resized": False, "interpolation": "none", "separator_pixels": 0,
            "transparent_padding_pixels": (rw + cw) * max(rh, ch) - rw * rh - cw * ch,
            "common_icc_retained": "icc_profile" in options,
            "common_color_chunks_retained": retained_color_chunks,
            "note": "Any transparent padding is outside the original image rectangles.",
        }
        overlap_w, overlap_h = min(rw, cw), min(rh, ch)
        reference_array = np.asarray(ref_image)[:overlap_h, :overlap_w, :]
        candidate_array = np.asarray(cand_image)[:overlap_h, :overlap_w, :]
        delta = np.abs(reference_array.astype(np.int16) -
                       candidate_array.astype(np.int16)).astype(np.uint8)
        metrics = pixel_metrics(delta)
        scope = "FULL_NATIVE" if equal_size else "OVERLAP_ONLY_NATIVE"
        result["comparison_scope"] = "full_image" if equal_size else "top_left_overlap_only"
        result["overlap_bounds_xywh"] = [0, 0, overlap_w, overlap_h]
        result["uncompared_pixels"] = {
            "reference": rw * rh - overlap_w * overlap_h,
            "candidate": cw * ch - overlap_w * overlap_h,
        }
        if equal_size:
            result["full_image_metrics"] = metrics
            result["exact_pixel_equal"] = metrics["mismatched_channels"] == 0
        else:
            result["overlap_metrics"] = metrics
            result["exact_pixel_equal"] = False
            add_issue(issues, "full_image_metrics_unavailable",
                      "Only real overlapping pixels are differenced; missing pixels are not filled with zero")
        rgb_path = output / (prefix + "__absdiff_RGB_" + scope + ".png")
        alpha_path = output / (prefix + "__absdiff_ALPHA_" + scope + ".png")
        maximum_path = output / (prefix + "__absdiff_MAX_CHANNEL_" + scope + ".png")
        # RGB PNG and opaque grayscale maps avoid hiding a diff behind a zero
        # difference-alpha channel. These maps use raw deltas, with no gain.
        Image.fromarray(delta[:, :, :3]).save(rgb_path, format="PNG")
        Image.fromarray(delta[:, :, 3]).save(alpha_path, format="PNG")
        Image.fromarray(np.max(delta, axis=2)).save(maximum_path, format="PNG")
        result["artifacts"]["absolute_difference"] = {
            "rgb_path": str(rgb_path), "alpha_path": str(alpha_path),
            "max_channel_path": str(maximum_path),
            "size": [overlap_w, overlap_h], "scope": result["comparison_scope"],
            "value_range": [0, 255], "gain": 1, "gamma_transform": False,
            "resized": False, "interpolation": "none", "masked_pixels": 0,
            "note": "Black means zero difference. Alpha-only changes appear in ALPHA/MAX_CHANNEL.",
        }
        if equal_size and not result["exact_pixel_equal"]:
            add_issue(issues, "pixel_difference",
                      "At least one decoded RGBA channel differs; no tolerance is allowed",
                      mismatched_channels=metrics["mismatched_channels"],
                      mismatched_pixels=metrics["mismatched_pixels"])
        if result["exact_pixel_equal"] is True and not issues:
            result["status"] = "PIXEL_IDENTICAL"
        return result
    except Exception as error:
        add_issue(issues, "comparison_error", str(error), error_type=type(error).__name__)
        return result
    finally:
        result["elapsed_ms"] = round((time.monotonic() - started) * 1000, 3)


def make_contact_sheets(results: list[dict[str, Any]], output: Path) -> list[dict[str, Any]]:
    """Optional derivative previews; never read back as quantitative evidence."""
    entries = [r for r in results if "side_by_side_full_native" in r["artifacts"]]
    artifacts: list[dict[str, Any]] = []
    columns, rows, cell_width, cell_height, header_height = 2, 4, 720, 400, 38
    per_sheet = columns * rows
    for start in range(0, len(entries), per_sheet):
        chunk = entries[start:start + per_sheet]
        used_rows = math.ceil(len(chunk) / columns)
        sheet = Image.new("RGB", (columns * cell_width, header_height + used_rows * cell_height),
                          (255, 255, 255))
        draw = ImageDraw.Draw(sheet)
        draw.text((12, 10), "DOWNSCALED PREVIEW ONLY - inspect FULL_NATIVE artifacts for evidence",
                  fill=(0, 0, 0))
        members: list[dict[str, Any]] = []
        for position, result in enumerate(chunk):
            x = (position % columns) * cell_width
            y = header_height + (position // columns) * cell_height
            label = ("%03d " % result["index"]) + result["name"]
            label = label.encode("ascii", errors="backslashreplace").decode("ascii")
            draw.text((x + 8, y + 6), label[:102], fill=(0, 0, 0))
            draw.text((x + 8, y + 22), result["status"] + " / PREVIEW", fill=(0, 0, 0))
            path = Path(result["artifacts"]["side_by_side_full_native"]["path"])
            with Image.open(path) as original:
                thumbnail = original.convert("RGBA")
            original_size = list(thumbnail.size)
            thumbnail.thumbnail((cell_width - 16, cell_height - 58), Image.Resampling.LANCZOS)
            # Background compositing is confined to this explicitly labeled preview.
            preview = Image.new("RGB", thumbnail.size, (238, 238, 238))
            preview.paste(thumbnail, (0, 0), thumbnail)
            sheet.paste(preview, (x + 8, y + 46))
            members.append({"comparison_index": result["index"], "source": str(path),
                            "source_size": original_size, "preview_size": list(thumbnail.size),
                            "preview_bounds_xywh": [x + 8, y + 46, thumbnail.width, thumbnail.height]})
        path = output / ("contact_sheet_%03d_DOWNSCALED_PREVIEW_ONLY.png" %
                         (start // per_sheet + 1))
        sheet.save(path, format="PNG")
        artifacts.append({"path": str(path), "kind": "DOWNSCALED_PREVIEW_ONLY",
                          "eligible_for_pixel_metrics": False, "members": members})
    return artifacts


def compare(args: argparse.Namespace) -> tuple[dict[str, Any], Path]:
    reference, candidate, output = prepare_paths(args)
    started_at, started = utc_now(), time.monotonic()
    dependencies = dependency_setup()
    common_size = parse_logical_size(args.logical_size) if args.logical_size else None
    reference_names, candidate_names = discover_pngs(reference), discover_pngs(candidate)
    pairs, mapping_info = read_mapping(args.mapping, reference_names, candidate_names, common_size)
    if not pairs:
        raise ValueError("No PNG comparisons were selected; an empty suite cannot be PIXEL_IDENTICAL")
    referenced = {pair["reference"] for pair in pairs}
    candidates = {pair["candidate"] for pair in pairs}
    unmapped = {"reference": sorted(set(reference_names) - referenced),
                "candidate": sorted(set(candidate_names) - candidates)}
    issues: list[dict[str, Any]] = []
    if unmapped["reference"] or unmapped["candidate"]:
        add_issue(issues, "unmapped_pngs",
                  "Explicit mapping omitted input PNGs; incomplete coverage cannot be PIXEL_IDENTICAL",
                  unmapped=unmapped)
    results = [compare_pair(index, pair, reference, candidate, output)
               for index, pair in enumerate(pairs, start=1)]
    contacts: list[dict[str, Any]] = []
    if args.contact_sheet:
        try:
            contacts = make_contact_sheets(results, output)
        except Exception as error:
            add_issue(issues, "preview_generation_error", str(error),
                      error_type=type(error).__name__)
    identical = sum(result["status"] == "PIXEL_IDENTICAL" for result in results)
    review = len(results) - identical
    status = "PIXEL_IDENTICAL" if review == 0 and not issues else "REVIEW_DIFFERENCE"
    report: dict[str, Any] = {
        "schema_version": 1, "tool": "strict_offscreen_png_comparison", "status": status,
        "started_at_utc": started_at, "finished_at_utc": utc_now(),
        "elapsed_ms": round((time.monotonic() - started) * 1000, 3),
        "reference_directory": str(reference), "candidate_directory": str(candidate),
        "output_directory": str(output), "dependencies": dependencies,
        "mapping": mapping_info,
        "policy": {
            "identity_basis": "Exact decoded RGBA8 values including RGB beneath transparent alpha",
            "pixel_tolerance": 0, "automatic_alignment": False, "automatic_color_transform": False,
            "full_native_image_resampling": False,
            "masking": {"enabled": False, "supported": False, "masks": [], "masked_pixels": 0},
            "required_scale": 2, "dpi_alone_proves_scale": False,
            "difference_map_gain": 1, "no_tolerance_auto_pass": True,
        },
        "summary": {
            "pairs": len(results), "PIXEL_IDENTICAL": identical, "REVIEW_DIFFERENCE": review,
            "reference_pngs_discovered": len(reference_names),
            "candidate_pngs_discovered": len(candidate_names),
            "missing_reference": [r["name"] for r in results if any(
                issue["code"] == "missing_reference" for issue in r["issues"])],
            "missing_candidate": [r["name"] for r in results if any(
                issue["code"] == "missing_candidate" for issue in r["issues"])],
            "dimension_mismatch": [r["name"] for r in results if r.get("dimensions_match") is False],
            "scale_2x_unverified_or_wrong": [r["name"] for r in results if any(
                check["status"] != "VERIFIED_2X" for check in r.get("scale_2x", {}).values())],
            "unmapped_pngs": unmapped,
        },
        "issues": issues, "comparisons": results, "contact_sheets": contacts,
        "limitations": [
            "Declared logical size verifies physical pixel dimensions against 2x; PNG pixels alone cannot prove the original capture process or detect a prior 1x upscale.",
            "RGBA8 pixel comparison performs no ICC/gamma conversion. Different color metadata forces review, even with equal raw pixels.",
            "16-bit PNGs are refused instead of silently quantizing them; this prevents false identity from a lossy Pillow conversion.",
            "Unequal dimensions have no full-image MAE/RMSE. Clearly marked overlap metrics/maps exclude nonexistent pixels and never authorize identity.",
            "A pixel identity result says nothing about keyboard, pointer, persistence, privacy or other interaction behavior.",
            "Contact sheets, when requested, are labeled downscaled previews and are never used for metrics or the identity decision.",
        ],
    }
    return report, output


class JSONArgumentParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        print(json_text({"tool": "strict_offscreen_png_comparison", "status": "REVIEW_DIFFERENCE",
                         "complete": False, "issues": [{"code": "argument_error", "message": message}]}))
        raise SystemExit(2)


def main() -> int:
    parser = JSONArgumentParser(description=__doc__)
    parser.add_argument("--reference", required=True, help="Read-only directory of reference PNGs")
    parser.add_argument("--candidate", required=True, help="Read-only directory of candidate PNGs")
    parser.add_argument("--output", required=True, help="New/empty directory for comparison artifacts")
    parser.add_argument("--mapping", help="JSON filename or inline JSON image mapping")
    parser.add_argument("--logical-size", help="Common logical WIDTHxHEIGHT; required to verify 2x unless mapped")
    parser.add_argument("--contact-sheet", action="store_true",
                        help="Also create separately labeled downscaled contact-sheet previews")
    args = parser.parse_args()
    try:
        report, output = compare(args)
        report["complete"] = True
        report_path = output / "comparison_report.json"
        report_path.write_text(json_text(report) + "\n", encoding="utf-8")
        print(json_text(report))
        return 0 if report["status"] == "PIXEL_IDENTICAL" else 1
    except Exception as error:
        report = {
            "tool": "strict_offscreen_png_comparison", "status": "REVIEW_DIFFERENCE",
            "complete": False, "finished_at_utc": utc_now(),
            "issues": [{"code": "setup_or_report_error", "message": str(error),
                        "error_type": type(error).__name__}],
        }
        print(json_text(report))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
