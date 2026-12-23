#!/usr/bin/env python3
"""Publish GitHub Release packages to HAP Store via its Open API."""

from __future__ import annotations

import argparse
import fnmatch
import http.client
import json
import os
from pathlib import Path
import re
import sys
from typing import Any
import uuid


HOST = "www.sydxky.cn"
ENDPOINT = "/api-open/upload_hap.php"
USER_AGENT = "HAP-Store-CLI/1.0"
CHUNK_SIZE = 1024 * 1024
MAX_FILE_SIZE = 2 * 1024**3
MAX_NOTES_LENGTH = 10000
TIMEOUT_SECONDS = 660
ALLOWED_EXTENSIONS = frozenset({".hap", ".app", ".hsp"})
DEFAULT_ASSET_PATTERN = "*.hap"
API_KEY_PATTERN = re.compile(r"hso_[0-9a-f]{64}")
KEY_REDACTION_PATTERN = re.compile(r"hso_[0-9a-f]{64}", re.IGNORECASE)
BEARER_REDACTION_PATTERN = re.compile(r"(Bearer\s+)\S+", re.IGNORECASE)


def redact_secrets(text: str, raw_key: str = "") -> str:
    """Scrub API keys and Authorization bearer tokens from log text."""
    sanitized = BEARER_REDACTION_PATTERN.sub(r"\1[REDACTED]", text)
    sanitized = KEY_REDACTION_PATTERN.sub("[REDACTED]", sanitized)
    trimmed_key = raw_key.strip()
    if trimmed_key and trimmed_key in sanitized:
        sanitized = sanitized.replace(trimmed_key, "[REDACTED]")
    return sanitized


def read_api_key() -> str:
    """Read and validate HAPSTORE_API_KEY without ever echoing its value."""
    key = os.environ.get("HAPSTORE_API_KEY", "").strip()
    if not key:
        raise ValueError("Environment variable HAPSTORE_API_KEY is required.")
    if not API_KEY_PATTERN.fullmatch(key):
        raise ValueError(
            "HAPSTORE_API_KEY format is invalid (expected hso_ followed by 64 lowercase hex characters)."
        )
    return key


def parse_app_id(raw_id: str | int) -> int:
    """Parse and validate a positive integer HAP Store application ID."""
    try:
        app_id = int(str(raw_id).strip())
    except ValueError as exc:
        raise ValueError("Application ID (--id) must be a positive integer.") from exc
    if app_id < 1:
        raise ValueError("Application ID (--id) must be a positive integer.")
    return app_id


def read_notes_file(path: Path | None) -> str | None:
    """Read optional UTF-8 update notes with a 10000-character hard limit and sanitize."""
    if path is None:
        return None
    if not path.is_file():
        raise ValueError(f"Notes file not found: {path.name}")
    with path.open(encoding="utf-8-sig") as handle:
        content = handle.read(MAX_NOTES_LENGTH + 1)
    if len(content) > MAX_NOTES_LENGTH:
        raise ValueError(f"Update notes exceed {MAX_NOTES_LENGTH} characters.")
    normalized = sanitize_notes(content, max_length=MAX_NOTES_LENGTH)
    return normalized if normalized else None


_FENCE_PATTERN = re.compile(r"^\s*(`{3,}|~{3,})")
_HEADING_PATTERN = re.compile(r"^\s*(#{1,6})\s+(.+?)\s*#*\s*$")
_SKIP_SECTION_ZH_PATTERN = re.compile(
    r"^(?:下载(?:安装)?|安装)(?:与(?:使用|安装|签名|校验|说明)|说明|方式|指南|步骤)?$"
)
_SKIP_SECTION_EN_PATTERN = re.compile(
    r"^(?:downloads?|install(?:ation)?|how\s+to\s+install)(?:\s*(?:&|and|/)\s*(?:use|usage|install(?:ation)?))?$",
    re.IGNORECASE,
)
_CHANGELOG_PATTERNS = (
    re.compile(r"^(?:\[)?full\s+changelog(?:\]\([^)]*\))?(?:\s*[:：].*)?$", re.IGNORECASE),
    re.compile(
        r"^(?:\[)?查看(?:自\s*.+?\s*以来的)?(?:全部|完整)(?:变更|更新|日志|改动|提交)(?:\]\([^)]*\))?(?:\s*[:：].*)?$"
    ),
    re.compile(
        r"^(?:\[)?(?:全部|完整)(?:变更|更新日志|更新说明|改动)(?:\]\([^)]*\))?\s*[:：]\s*(?:<?(?:https?://|www\.)|\[[^\]]+\]\(\s*<?(?:https?://|www\.))",
        re.IGNORECASE,
    ),
    re.compile(
        r"^\[[^\]]+\]\(\s*<?https?://[^\s)>]+/compare/[^\s)>]+>?\s*\)$",
        re.IGNORECASE,
    ),
)
_REF_LINK_DEF_PATTERN = re.compile(
    r"^\s*\[[^\]]+\]:\s*<?(?:https?://|www\.|mailto:|tg://)[^\s>]+>?(?:\s+.*)?$",
    re.IGNORECASE,
)
_MD_IMAGE_URL_PATTERN = re.compile(
    r"!\[[^\]]*\]\(\s*<?(?:https?://|www\.)(?:\([^)\s]*\)|[^)\s])+>?(?:\s+(?:\"[^\"]*\"|'[^']*'))?\s*\)",
    re.IGNORECASE,
)
_MD_LINK_URL_PATTERN = re.compile(
    r"\[([^\]]*)\]\(\s*<?(?:https?://|www\.|mailto:|tg://)(?:\([^)\s]*\)|[^)\s])+>?(?:\s+(?:\"[^\"]*\"|'[^']*'))?\s*\)",
    re.IGNORECASE,
)
_ANGLE_URL_PATTERN = re.compile(r"<(?:https?://|www\.|mailto:|tg://)[^>\s]+>", re.IGNORECASE)
_BACKTICK_URL_PATTERN = re.compile(r"`(?:https?://|www\.|mailto:|tg://)[^`\s]+`", re.IGNORECASE)
_PAREN_URL_PATTERN = re.compile(
    r"(?:\(\s*(?:https?://|www\.)[^\s)]+\s*\)|（\s*(?:https?://|www\.)[^\s）]+\s*）)",
    re.IGNORECASE,
)
_BARE_HTTP_URL_PATTERN = re.compile(
    r"https?://[^\s<>()\[\]\"'`，。；：！？、）】【》」』]+",
    re.IGNORECASE,
)
_BARE_WWW_URL_PATTERN = re.compile(
    r"(?<![\w/])www\.[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+(?:[^\s<>()\[\]\"'`，。；：！？、）】【》」』]*)",
    re.IGNORECASE,
)
_EMPTY_LIST_ITEM_PATTERN = re.compile(r"^\s*(?:>+\s*)?(?:[-*+•]|\d+[.)])?\s*[:：]?\s*$")
_MULTI_SPACE_PATTERN = re.compile(r"[ \t]{2,}")
_SENTENCE_END_CHARS = frozenset("。！？.!?;；")


def _is_skipped_section_heading(title: str) -> bool:
    cleaned = title.replace("*", "").replace("_", "").replace("`", "")
    cleaned = re.sub(r"^[^\w]+|[^\w]+$", "", cleaned)
    cleaned = _MULTI_SPACE_PATTERN.sub(" ", cleaned).strip()
    if not cleaned:
        return False
    return bool(
        _SKIP_SECTION_ZH_PATTERN.fullmatch(cleaned)
        or _SKIP_SECTION_EN_PATTERN.fullmatch(cleaned)
    )


def _is_changelog_line(line: str) -> bool:
    stripped = re.sub(r"^\s*(?:[-*+•]|\d+[.)])\s+", "", line).strip()
    if not stripped:
        return False
    normalized = stripped.replace("**", "").replace("__", "")
    if len(normalized) >= 2 and normalized[0] in {"*", "_"} and normalized[-1] == normalized[0]:
        normalized = normalized[1:-1].strip()
    return any(pattern.fullmatch(normalized) for pattern in _CHANGELOG_PATTERNS)


def _strip_line_urls(line: str) -> str | None:
    if not line.strip():
        return ""
    updated = line
    updated = _MD_IMAGE_URL_PATTERN.sub("", updated)
    updated = _MD_LINK_URL_PATTERN.sub(r"\1", updated)
    updated = _ANGLE_URL_PATTERN.sub("", updated)
    updated = _BACKTICK_URL_PATTERN.sub("", updated)
    updated = _PAREN_URL_PATTERN.sub("", updated)
    updated = _BARE_HTTP_URL_PATTERN.sub("", updated)
    updated = _BARE_WWW_URL_PATTERN.sub("", updated)
    if updated != line:
        leading_len = len(updated) - len(updated.lstrip(" \t"))
        leading = updated[:leading_len]
        body = _MULTI_SPACE_PATTERN.sub(" ", updated[leading_len:]).rstrip()
        updated = f"{leading}{body}"
        if not updated.strip() or _EMPTY_LIST_ITEM_PATTERN.fullmatch(updated):
            return None
        return updated
    return updated.rstrip()


def _truncate_notes(text: str, max_length: int) -> str:
    if max_length <= 0:
        return ""
    if len(text) <= max_length:
        return text
    suffix = "..."
    if max_length <= len(suffix):
        return text[:max_length]
    budget = max_length - len(suffix)
    candidate = text[:budget]
    min_keep = budget // 2

    cut = -1
    newline_pos = candidate.rfind("\n")
    if newline_pos >= min_keep:
        cut = newline_pos
    if cut < 0:
        for idx in range(len(candidate) - 1, min_keep - 1, -1):
            if candidate[idx] in _SENTENCE_END_CHARS:
                cut = idx + 1
                break
    if cut < 0 and newline_pos > 0:
        cut = newline_pos
    if cut < 0:
        for idx in range(len(candidate) - 1, -1, -1):
            if candidate[idx] in _SENTENCE_END_CHARS:
                cut = idx + 1
                break
    if cut < 0:
        space_pos = max(candidate.rfind(" "), candidate.rfind("\t"))
        if space_pos >= min_keep:
            cut = space_pos

    if cut > 0:
        prefix = candidate[:cut].rstrip() or candidate.rstrip()
    else:
        prefix = candidate.rstrip()
    return f"{prefix}{suffix}"


def sanitize_notes(text: str | None, max_length: int = MAX_NOTES_LENGTH) -> str:
    """Remove download/install sections, changelog links, and external URLs from release notes."""
    if text is None:
        return ""
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    kept: list[str] = []
    skip_level: int | None = None
    fence_char: str | None = None
    fence_len = 0

    for line in normalized.split("\n"):
        fence_match = _FENCE_PATTERN.match(line)
        if fence_char is not None:
            if (
                fence_match
                and fence_match.group(1)[0] == fence_char
                and len(fence_match.group(1)) >= fence_len
                and not line[fence_match.end():].strip()
            ):
                fence_char = None
                fence_len = 0
            if skip_level is not None:
                continue
            if _REF_LINK_DEF_PATTERN.fullmatch(line) or _is_changelog_line(line):
                continue
            cleaned_line = _strip_line_urls(line)
            if cleaned_line is not None:
                kept.append(cleaned_line)
            continue

        if fence_match:
            fence_char = fence_match.group(1)[0]
            fence_len = len(fence_match.group(1))
            if skip_level is not None:
                continue
            cleaned_line = _strip_line_urls(line)
            if cleaned_line is not None:
                kept.append(cleaned_line)
            continue

        heading_match = _HEADING_PATTERN.match(line)
        if heading_match:
            level = len(heading_match.group(1))
            title = heading_match.group(2)
            if skip_level is not None and level <= skip_level:
                skip_level = None
            if skip_level is None and _is_skipped_section_heading(title):
                skip_level = level
                continue

        if skip_level is not None:
            continue
        if _REF_LINK_DEF_PATTERN.fullmatch(line) or _is_changelog_line(line):
            continue
        cleaned_line = _strip_line_urls(line)
        if cleaned_line is not None:
            kept.append(cleaned_line)

    collapsed = re.sub(r"\n{3,}", "\n\n", "\n".join(kept)).strip()
    return _truncate_notes(collapsed, max_length)


def format_notes_preview_markdown(notes: str | None) -> str:
    """Format sanitized update_notes preview as Markdown for GITHUB_STEP_SUMMARY."""
    if not notes:
        return (
            "### HAP Store 清洗后更新说明\n\n"
            "清洗后为空，本次提交将省略 `update_notes` 字段。\n\n"
        )
    tilde_runs = [len(match.group(0)) for match in re.finditer(r"~{3,}", notes)]
    fence = "~" * max(4, (max(tilde_runs) + 1) if tilde_runs else 4)
    return (
        f"### HAP Store 清洗后更新说明（{len(notes)} 字符）\n\n"
        f"{fence}markdown\n"
        f"{notes}\n"
        f"{fence}\n\n"
    )


def emit_notes_preview(notes: str | None, raw_key: str = "") -> None:
    """Print sanitized notes preview to stdout and append to GITHUB_STEP_SUMMARY."""
    key = raw_key or os.environ.get("HAPSTORE_API_KEY", "").strip()
    safe_notes = redact_secrets(notes, key) if notes else ""
    if safe_notes:
        print(
            f"=== Sanitized HAP Store update_notes ({len(safe_notes)} chars) ===\n"
            f"{safe_notes}\n"
            "=== End sanitized HAP Store update_notes ==="
        )
    else:
        print("=== Sanitized HAP Store update_notes (empty; update_notes will be omitted) ===")

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY", "").strip()
    if summary_path:
        markdown = redact_secrets(format_notes_preview_markdown(safe_notes), key)
        with Path(summary_path).open("a", encoding="utf-8", newline="\n") as handle:
            handle.write(markdown)


def format_release_notes(
    body: str | None,
    release_url: str = "",
    max_length: int = MAX_NOTES_LENGTH,
) -> str:
    """Sanitize release body for HAP Store without appending any external URL."""
    del release_url
    return sanitize_notes(body, max_length=max_length)


def select_release_asset(assets: list[dict[str, Any]], pattern: str | None = None) -> str:
    """Select exactly one release asset matching pattern (default *.hap)."""
    effective_pattern = (pattern or "").strip() or DEFAULT_ASSET_PATTERN
    all_names = [
        item["name"]
        for item in assets
        if isinstance(item, dict) and isinstance(item.get("name"), str)
    ]
    matches = [name for name in all_names if fnmatch.fnmatchcase(name, effective_pattern)]
    if not matches:
        available = ", ".join(all_names) if all_names else "(none)"
        raise ValueError(
            f"No release asset matched pattern '{effective_pattern}'. Available assets: {available}."
        )
    if len(matches) > 1:
        matched_list = ", ".join(matches)
        raise ValueError(
            f"Expected exactly 1 release asset matching '{effective_pattern}', found {len(matches)}: "
            f"{matched_list}. Set HAPSTORE_ASSET_PATTERN to match a single package."
        )
    selected = matches[0]
    if any(ch in selected for ch in ("\r", "\n", "\t", "/", "\\")) or selected in {".", ".."}:
        raise ValueError(f"Matched release asset name is unsafe: {selected!r}.")
    return selected


def prepare_release_metadata(
    release_json_path: Path,
    notes_output_path: Path,
    pattern: str | None = None,
) -> tuple[str, str]:
    """Validate release JSON, write truncated notes.md, and return (tag, asset_name)."""
    with release_json_path.open(encoding="utf-8-sig") as handle:
        data = json.load(handle)
    if not isinstance(data, dict):
        raise ValueError("Release metadata payload must be a JSON object.")
    if data.get("isDraft"):
        raise ValueError("Release is a draft; skipping HAP Store sync.")
    if data.get("isPrerelease"):
        raise ValueError("Release is a prerelease; skipping HAP Store sync.")

    tag = str(data.get("tagName") or "").strip()
    if not tag or any(ch in tag for ch in ("\r", "\n", "\t")):
        raise ValueError("Release tagName is missing or invalid.")

    assets = data.get("assets")
    if not isinstance(assets, list):
        assets = []
    effective_pattern = pattern if pattern is not None else os.environ.get("HAPSTORE_ASSET_PATTERN", "")
    asset_name = select_release_asset(assets, effective_pattern)

    notes = format_release_notes(data.get("body"), str(data.get("url") or ""))
    notes_output_path.parent.mkdir(parents=True, exist_ok=True)
    notes_output_path.write_text(notes, encoding="utf-8", newline="\n")
    return tag, asset_name


def validate_package(package: Path) -> tuple[str, int]:
    """Validate package path, allowed extension, and size bounds."""
    extension = package.suffix.lower()
    if extension not in ALLOWED_EXTENSIONS or not package.is_file():
        raise ValueError("Package must be an existing .hap, .app, or .hsp file.")
    size = package.stat().st_size
    if not 0 < size <= MAX_FILE_SIZE:
        raise ValueError("Package size must be greater than 0 bytes and at most 2 GiB.")
    return extension, size


def build_multipart_envelope(
    boundary: str,
    fields: dict[str, Any],
    extension: str,
) -> tuple[bytes, bytes]:
    """Construct multipart/form-data prefix and suffix matching HAP Store Open API."""
    preamble = bytearray()
    for name, value in fields.items():
        if value is not None:
            preamble.extend(
                f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n'.encode("utf-8")
            )
            preamble.extend(str(value).encode("utf-8"))
            preamble.extend(b"\r\n")
    preamble.extend(
        f'--{boundary}\r\nContent-Disposition: form-data; name="hap_file"; filename="package{extension}"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n'.encode("utf-8")
    )
    return bytes(preamble), f"\r\n--{boundary}--\r\n".encode("utf-8")


def _extract_error_message(raw_body: bytes, key: str) -> str:
    if not raw_body:
        return ""
    try:
        parsed = json.loads(raw_body.decode("utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError):
        return ""
    if isinstance(parsed, dict) and parsed.get("message"):
        return redact_secrets(str(parsed["message"]).strip(), key)
    return ""


def verify_api_key(key: str) -> None:
    """Send HEAD request to verify API key (expects HTTP 204)."""
    headers = {
        "Authorization": f"Bearer {key}",
        "User-Agent": USER_AGENT,
    }
    connection = http.client.HTTPSConnection(HOST, timeout=TIMEOUT_SECONDS)
    try:
        connection.request("HEAD", ENDPOINT, headers=headers)
        response = connection.getresponse()
        if response.status == 204:
            return
        raw_body = response.read(CHUNK_SIZE)
        if response.status in {401, 403}:
            raise ValueError(f"HAP Store API key is invalid or disabled (HTTP {response.status}).")
        message = _extract_error_message(raw_body, key)
        detail = f": {message}" if message else ""
        raise ValueError(f"HAP Store API key verification failed (HTTP {response.status}){detail}.")
    finally:
        connection.close()


def upload_package(
    key: str,
    app_id: int,
    package: Path,
    update_notes: str | None = None,
) -> tuple[dict[str, Any], int]:
    """Stream multipart/form-data package update to HAP Store Open API."""
    extension, _ = validate_package(package)
    if update_notes is not None and len(update_notes) > MAX_NOTES_LENGTH:
        raise ValueError(f"Update notes exceed {MAX_NOTES_LENGTH} characters.")

    fields: dict[str, Any] = {
        "operation": "update",
        "id": app_id,
    }
    effective_notes = sanitize_notes(update_notes) if update_notes is not None else None
    if effective_notes:
        fields["update_notes"] = effective_notes

    boundary = uuid.uuid4().hex
    prefix, suffix = build_multipart_envelope(boundary, fields, extension)
    headers = {
        "Authorization": f"Bearer {key}",
        "User-Agent": USER_AGENT,
        "Content-Type": f"multipart/form-data; boundary={boundary}",
    }

    connection = http.client.HTTPSConnection(HOST, timeout=TIMEOUT_SECONDS)
    try:
        with package.open("rb") as stream:
            file_size = os.fstat(stream.fileno()).st_size
            if not 0 < file_size <= MAX_FILE_SIZE:
                raise ValueError("Package size must be greater than 0 bytes and at most 2 GiB.")
            headers["Content-Length"] = str(len(prefix) + file_size + len(suffix))
            connection.request("POST", ENDPOINT, headers=headers)
            connection.send(prefix)
            remaining = file_size
            while remaining:
                chunk = stream.read(min(CHUNK_SIZE, remaining))
                if not chunk:
                    raise ValueError("Package was modified while uploading; please retry.")
                connection.send(chunk)
                remaining -= len(chunk)
            connection.send(suffix)

        response = connection.getresponse()
        raw_body = response.read(CHUNK_SIZE)
        if response.status in {401, 403}:
            raise ValueError(f"HAP Store API key is invalid or disabled (HTTP {response.status}).")
        try:
            data = json.loads(raw_body.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError):
            raise ValueError(
                f"HAP Store returned HTTP {response.status} with non-JSON response."
            ) from None

        if not isinstance(data, dict) or response.status != 200 or data.get("status") != "success":
            message = ""
            if isinstance(data, dict) and data.get("message"):
                message = redact_secrets(str(data["message"]).strip(), key)
            detail = f": {message}" if message else ""
            raise ValueError(f"HAP Store upload failed (HTTP {response.status}){detail}.")
        return data, file_size
    finally:
        connection.close()


def _extract_field(payload: dict[str, Any], *keys: str) -> Any:
    containers: list[dict[str, Any]] = [payload]
    nested = payload.get("data")
    if isinstance(nested, dict):
        containers.append(nested)
    for container in containers:
        for key in keys:
            if key in container and container[key] is not None and container[key] != "":
                return container[key]
    return None


def format_size(size_bytes: int) -> str:
    """Format byte size with human-readable units and exact byte count."""
    units = ("B", "KiB", "MiB", "GiB")
    value = float(size_bytes)
    unit = units[0]
    for candidate in units:
        unit = candidate
        if value < 1024.0 or candidate == units[-1]:
            break
        value /= 1024.0
    if unit == "B":
        return f"{size_bytes} B"
    return f"{value:.2f} {unit} ({size_bytes:,} bytes)"


def format_review_status(result: dict[str, Any]) -> str:
    """Format HAP Store review status (0=待审核, 1=已上架)."""
    raw_status = _extract_field(
        result,
        "review_status",
        "audit_status",
        "publish_status",
        "app_status",
        "is_approved",
        "approved",
        "status_code",
        "state",
    )
    if raw_status is None and isinstance(result.get("data"), dict):
        nested_status = result["data"].get("status")
        if nested_status is not None and str(nested_status) in {"0", "1"}:
            raw_status = nested_status

    if raw_status is None:
        return "未知"
    if isinstance(raw_status, bool):
        return "已上架 (1)" if raw_status else "待审核 (0)"
    text = str(raw_status).strip()
    if text == "0":
        return "待审核 (0)"
    if text == "1":
        return "已上架 (1)"
    return text


def extract_version(result: dict[str, Any]) -> str:
    """Extract returned application version string if present."""
    version = _extract_field(result, "version", "version_name", "versionName", "app_version")
    version_code = _extract_field(result, "version_code", "versionCode")
    if version is not None and version_code is not None and str(version_code) not in str(version):
        return f"{version} ({version_code})"
    if version is not None:
        return str(version)
    if version_code is not None:
        return str(version_code)
    return "未知"


def extract_edit_url(result: dict[str, Any]) -> str:
    """Extract submission edit/manage URL if present."""
    raw_url = _extract_field(
        result,
        "edit_url",
        "editUrl",
        "manage_url",
        "manageUrl",
        "submission_url",
        "url",
        "app_url",
        "detail_url",
    )
    if raw_url is None:
        return "N/A"
    url = str(raw_url).strip()
    if url.startswith("/"):
        return f"https://{HOST}{url}"
    return url or "N/A"


def write_summary(
    tag: str,
    app_id: int,
    package_name: str,
    file_size: int,
    result: dict[str, Any],
    raw_key: str = "",
) -> None:
    """Write publish summary to stdout and $GITHUB_STEP_SUMMARY when available."""
    tag_display = tag.strip() or "N/A"
    size_display = format_size(file_size)
    version_display = redact_secrets(extract_version(result), raw_key)
    review_display = redact_secrets(format_review_status(result), raw_key)
    edit_url = redact_secrets(extract_edit_url(result), raw_key)
    message = _extract_field(result, "message")
    message_display = redact_secrets(str(message).strip(), raw_key) if message else ""

    lines = [
        "HAP Store publish succeeded:",
        f"  Tag: {tag_display}",
        f"  App ID: {app_id}",
        f"  Package: {package_name} ({size_display})",
        f"  Version: {version_display}",
        f"  Review Status: {review_display}",
        f"  Edit URL: {edit_url}",
    ]
    if message_display:
        lines.append(f"  Message: {message_display}")
    print("\n".join(lines))

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY", "").strip()
    if summary_path:
        def _esc(value: str) -> str:
            return value.replace("|", "\\|").replace("\n", " ")

        md_lines = [
            "### HAP Store Sync Summary",
            "",
            "| Field | Value |",
            "| --- | --- |",
            f"| Release Tag | `{_esc(tag_display)}` |",
            f"| App ID | `{app_id}` |",
            f"| Package | `{_esc(package_name)}` ({_esc(size_display)}) |",
            f"| Version | `{_esc(version_display)}` |",
            f"| Review Status | {_esc(review_display)} |",
            f"| Edit URL | {_esc(edit_url)} |",
        ]
        if message_display:
            md_lines.append(f"| Message | {_esc(message_display)} |")
        md_lines.append("")
        with Path(summary_path).open("a", encoding="utf-8", newline="\n") as handle:
            handle.write("\n".join(md_lines) + "\n")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Upload a release package to HAP Store via Open API."
    )
    parser.add_argument("--id", required=True, help="HAP Store application ID")
    parser.add_argument("--package", type=Path, required=True, help="Path to .hap/.app/.hsp file")
    parser.add_argument("--notes-file", type=Path, default=None, help="Optional UTF-8 notes file")
    parser.add_argument("--tag", default="", help="GitHub Release tag for summary output")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    raw_key = os.environ.get("HAPSTORE_API_KEY", "").strip()
    try:
        app_id = parse_app_id(args.id)
        validate_package(args.package)
        update_notes = read_notes_file(args.notes_file)
        api_key = read_api_key()
        verify_api_key(api_key)
        result, file_size = upload_package(api_key, app_id, args.package, update_notes)
        write_summary(
            tag=args.tag,
            app_id=app_id,
            package_name=args.package.name,
            file_size=file_size,
            result=result,
            raw_key=api_key,
        )
        return 0
    except (ValueError, OSError, http.client.HTTPException) as error:
        print(redact_secrets(f"HAP Store sync failed: {error}", raw_key), file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
