#!/usr/bin/env python3
"""Query GHCR directly and update the auto-generated image catalog in README.md.

Uses only the Python 3 standard library. Authenticates to GHCR with GITHUB_TOKEN
(when set) or anonymously for public packages, resolves the :latest manifest
digest, compressed transfer size, build date, and every tag currently aliasing
that same release digest.
"""

from __future__ import annotations

import argparse
import base64
import concurrent.futures
import dataclasses
import hashlib
import http.client
import json
import os
import pathlib
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

REGISTRY_HOST = "ghcr.io"
ACCEPT_MANIFESTS = ", ".join(
    [
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.docker.distribution.manifest.v2+json",
        "application/vnd.cirruslabs.tart.manifest.v1+json",
    ]
)

START_MARKER = "<!-- CATALOG:START -->"
END_MARKER = "<!-- CATALOG:END -->"

DATE_RE = re.compile(r"^(\d{4}-\d{2}-\d{2})(?:-([0-9a-f]{7,40}))?$")
SHORT_SHA_RE = re.compile(r"^[0-9a-f]{7,40}$")

# Canonical catalog layout matching the repository's build DAGs.
TIERS = ["arch", "cachyos/v3", "cachyos/v4", "cachyos/znver4"]

CATALOG_SECTIONS: list[tuple[str, str, list[str]]] = [
    (
        "Linux — Base Images",
        "Minimal Arch Linux and CachyOS microarchitecture bases (`x86-64`, `x86-64-v3`, `x86-64-v4`, `znver4`).",
        [f"{t}/base" for t in TIERS],
    ),
    (
        "Linux — Vulkan & Inference",
        "Minimal headless Vulkan runtimes and compile-once inference images (`llama.cpp`, `whisper.cpp`, `transcribe.cpp`, and batch job runner).",
        [
            *[f"{t}/vulkan" for t in TIERS],
            *[f"{t}/vulkan/llamacpp" for t in TIERS],
            *[f"{t}/vulkan/whispercpp" for t in TIERS],
            *[f"{t}/vulkan/transcribecpp" for t in TIERS],
            *[f"{t}/vulkan/transcribecpp/jobs" for t in TIERS],
        ],
    ),
    (
        "Linux — Dev, ROCm, Rust & IDE",
        "Interactive development environments (`tux` user, `base-devel`, Chaotic-AUR, `paru`), AMD ROCm + PyTorch, Rust toolchains, and `code-server`.",
        [
            *[f"{t}/dev" for t in TIERS],
            "arch/rocm",
            *[f"{t}/dev/rust" for t in TIERS],
            *[f"{t}/dev/rust-common" for t in TIERS],
            *[f"{t}/dev/rust-common/code-server" for t in TIERS],
        ],
    ),
    (
        "Windows — MSVC & Rust (Server Core LTSC 2025)",
        "Layered Windows Server Core LTSC 2025 containers built on `windows-2025`.",
        [
            "windows/base",
            "windows/msvc",
            "windows/msvc/rust",
            "windows/msvc/rust/common",
        ],
    ),
    (
        "macOS — Tart VM Images (Apple Silicon)",
        "Offline-provisioned macOS 26 Tart VM images pushed as OCI artifacts (pull with `tart clone`).",
        [
            "macos-rust",
        ],
    ),
]


@dataclasses.dataclass
class ImageInfo:
    name: str
    published: bool = False
    digest: str = ""
    size_bytes: int = 0
    matching_tags: list[str] = dataclasses.field(default_factory=list)
    other_release_tags: list[str] = dataclasses.field(default_factory=list)
    built_date: str = ""
    revision: str = ""
    error: str = ""


def format_size(num_bytes: int) -> str:
    if num_bytes <= 0:
        return "—"
    gib = 1024 ** 3
    mib = 1024 ** 2
    kib = 1024
    if num_bytes >= gib:
        return f"{num_bytes / gib:.2f} GiB"
    if num_bytes >= mib:
        return f"{num_bytes / mib:.1f} MiB"
    if num_bytes >= kib:
        return f"{num_bytes / kib:.1f} KiB"
    return f"{num_bytes} B"


def fetch_token(repo: str, actor: str | None, github_token: str | None) -> str:
    url = (
        f"https://{REGISTRY_HOST}/token"
        f"?service={REGISTRY_HOST}&scope={urllib.parse.quote(f'repository:{repo}:pull')}"
    )
    req = urllib.request.Request(url)
    if github_token:
        creds = base64.b64encode(f"{actor or 'x-access-token'}:{github_token}".encode()).decode()
        req.add_header("Authorization", f"Basic {creds}")
    with urllib.request.urlopen(req, timeout=30) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    token = data.get("token") or data.get("access_token")
    if not token:
        raise RuntimeError(f"Empty GHCR token response for {repo}")
    return token


class RegistryClient:
    """Keep-alive HTTPS client for a single GHCR repository."""

    def __init__(self, repo: str, token: str) -> None:
        self.repo = repo
        self.token = token
        self.conn = http.client.HTTPSConnection(REGISTRY_HOST, timeout=30)

    def close(self) -> None:
        try:
            self.conn.close()
        except Exception:
            pass

    def request(
        self,
        method: str,
        path: str,
        accept: str | None = None,
        follow_redirects: bool = True,
    ) -> tuple[int, dict[str, str], bytes]:
        headers = {"Authorization": f"Bearer {self.token}"}
        if accept:
            headers["Accept"] = accept

        for attempt in range(2):
            try:
                self.conn.request(method, path, headers=headers)
                resp = self.conn.getresponse()
                body = resp.read() if method != "HEAD" else b""
                resp_headers = {k.lower(): v for k, v in resp.getheaders()}
                status = resp.status
                break
            except (http.client.HTTPException, OSError):
                self.close()
                self.conn = http.client.HTTPSConnection(REGISTRY_HOST, timeout=30)
                if attempt == 1:
                    raise

        if follow_redirects and status in (301, 302, 303, 307, 308) and "location" in resp_headers:
            req = urllib.request.Request(resp_headers["location"], method=method)
            with urllib.request.urlopen(req, timeout=30) as r:
                rbody = r.read() if method != "HEAD" else b""
                rheaders = {k.lower(): v for k, v in r.headers.items()}
                return r.status, rheaders, rbody

        return status, resp_headers, body

    def list_tags(self) -> list[str]:
        tags: list[str] = []
        path: str | None = f"/v2/{self.repo}/tags/list?n=100"
        while path:
            status, headers, body = self.request("GET", path)
            if status in (401, 403, 404):
                return []
            if status != 200:
                raise RuntimeError(f"tags/list HTTP {status}")
            payload = json.loads(body.decode("utf-8"))
            tags.extend(payload.get("tags") or [])
            link = headers.get("link", "")
            m = re.search(r'<([^>]+)>;\s*rel="next"', link)
            path = m.group(1) if m else None
        return tags

    def get_manifest(self, ref: str) -> tuple[str, dict[str, Any]]:
        status, headers, body = self.request(
            "GET", f"/v2/{self.repo}/manifests/{urllib.parse.quote(ref, safe=':')}", accept=ACCEPT_MANIFESTS
        )
        if status != 200:
            raise FileNotFoundError(f"manifest {ref} HTTP {status}")
        digest = headers.get("docker-content-digest") or ("sha256:" + hashlib.sha256(body).hexdigest())
        return digest, json.loads(body.decode("utf-8"))

    def head_manifest_digest(self, ref: str) -> str | None:
        status, headers, _ = self.request(
            "HEAD", f"/v2/{self.repo}/manifests/{urllib.parse.quote(ref, safe=':')}", accept=ACCEPT_MANIFESTS
        )
        if status != 200:
            return None
        return headers.get("docker-content-digest")

    def get_blob_json(self, digest: str) -> dict[str, Any] | None:
        status, _, body = self.request("GET", f"/v2/{self.repo}/blobs/{digest}")
        if status != 200:
            return None
        try:
            return json.loads(body.decode("utf-8"))
        except Exception:
            return None


def sort_release_tags(tags: list[str]) -> list[str]:
    """Order release tags cleanly: latest, YYYY-MM-DD-<sha>, YYYY-MM-DD, semver/other, short-sha."""

    def sort_key(tag: str) -> tuple[int, str]:
        if tag == "latest":
            return (0, "")
        m = DATE_RE.match(tag)
        if m:
            if m.group(2):
                return (1, tag)
            return (2, tag)
        if SHORT_SHA_RE.match(tag):
            return (4, tag)
        return (3, tag)

    return sorted(set(tags), key=sort_key)


def extract_date_from_iso(iso: str | None) -> str:
    if not iso:
        return ""
    m = re.match(r"^(\d{4}-\d{2}-\d{2})", iso.strip())
    return m.group(1) if m else ""


def inspect_image(owner: str, name: str, actor: str | None, github_token: str | None) -> ImageInfo:
    info = ImageInfo(name=name)
    repo = f"{owner}/{name}"
    try:
        token = fetch_token(repo, actor, github_token)
    except urllib.error.HTTPError as exc:
        if exc.code in (401, 403, 404):
            return info
        info.error = f"token error: HTTP {exc.code}"
        return info
    except Exception as exc:
        info.error = f"token error: {exc}"
        return info

    client = RegistryClient(repo, token)
    try:
        all_tags = [t for t in client.list_tags() if not t.endswith((".sig", ".att", ".sbom"))]
        if not all_tags:
            return info

        primary_ref = "latest" if "latest" in all_tags else sorted(all_tags)[-1]
        try:
            digest, manifest = client.get_manifest(primary_ref)
        except FileNotFoundError:
            return info

        info.published = True
        info.digest = digest

        # Resolve single-platform manifest if :latest is an OCI index / manifest list.
        target_manifest = manifest
        if "manifests" in manifest and "layers" not in manifest:
            candidates = manifest.get("manifests") or []
            chosen = None
            for entry in candidates:
                plat = entry.get("platform") or {}
                if plat.get("architecture") and plat.get("architecture") != "unknown":
                    chosen = entry
                    break
            if chosen is None and candidates:
                chosen = candidates[0]
            if chosen and chosen.get("digest"):
                _, target_manifest = client.get_manifest(chosen["digest"])

        layers = target_manifest.get("layers") or []
        config_desc = target_manifest.get("config") or {}
        info.size_bytes = sum(int(layer.get("size", 0)) for layer in layers) + int(
            config_desc.get("size", 0)
        )

        # Read build metadata from manifest annotations and/or image config blob.
        annotations = {
            **(manifest.get("annotations") or {}),
            **(target_manifest.get("annotations") or {}),
        }
        created = annotations.get("org.opencontainers.image.created", "")
        revision = annotations.get("org.opencontainers.image.revision", "")

        cfg_digest = config_desc.get("digest", "")
        cfg_media = config_desc.get("mediaType", "")
        cfg_size = int(config_desc.get("size", 0))
        if cfg_digest and "json" in cfg_media and 0 < cfg_size <= 2 * 1024 * 1024:
            cfg = client.get_blob_json(cfg_digest)
            if isinstance(cfg, dict):
                labels = (cfg.get("config") or {}).get("Labels") or {}
                created = created or labels.get("org.opencontainers.image.created") or cfg.get("created", "")
                revision = revision or labels.get("org.opencontainers.image.revision", "")

        info.built_date = extract_date_from_iso(created)
        info.revision = revision

        # Determine which tags alias the exact :latest release digest (plus any
        # non-date/non-sha custom release tags that might exist).
        matching = [primary_ref]
        other_release: list[str] = []

        # Pick candidate tags to HEAD: all tags if <= 30, otherwise newest date tags + all non-date tags.
        date_tags = sorted([t for t in all_tags if DATE_RE.match(t)], reverse=True)
        non_date_tags = [t for t in all_tags if t != primary_ref and not DATE_RE.match(t)]
        if len(all_tags) <= 30:
            check_tags = [t for t in all_tags if t != primary_ref]
        else:
            check_tags = list(dict.fromkeys(date_tags[:10] + non_date_tags))

        for tag in check_tags:
            tag_digest = client.head_manifest_digest(tag)
            if tag_digest == digest:
                matching.append(tag)
            elif not DATE_RE.match(tag) and not SHORT_SHA_RE.match(tag):
                other_release.append(tag)

        info.matching_tags = sort_release_tags(matching)
        info.other_release_tags = sorted(set(other_release))

        # Fall back to date tag if image config lacks a created timestamp (e.g. Tart OCI).
        if not info.built_date:
            for tag in info.matching_tags:
                m = DATE_RE.match(tag)
                if m:
                    info.built_date = m.group(1)
                    break

        return info
    except Exception as exc:
        info.error = str(exc)
        return info
    finally:
        client.close()


def package_url(owner: str, name: str) -> str:
    encoded = urllib.parse.quote(name, safe="")
    return f"https://github.com/users/{owner}/packages/container/package/{encoded}"


def render_catalog(owner: str, results: dict[str, ImageInfo]) -> str:
    lines: list[str] = []
    lines.append(
        "> Auto-updated daily directly from GHCR manifests. "
        "Sizes reflect compressed OCI transfer sizes; **Release Tags** lists every tag pointing to the current `:latest` digest."
    )
    lines.append("")

    pinned_lines: list[str] = []

    for title, description, images in CATALOG_SECTIONS:
        lines.append(f"### {title}")
        lines.append("")
        lines.append(description)
        lines.append("")
        lines.append("| Image | Release Tags | Digest | Size | Built |")
        lines.append("| --- | --- | --- | ---: | --- |")

        for name in images:
            info = results[name]
            link = f"[`{name}`]({package_url(owner, name)})"
            if not info.published:
                lines.append(f"| {link} | *(not yet published)* | — | — | — |")
                continue

            tags_str = ", ".join(f"`{t}`" for t in info.matching_tags)
            if info.other_release_tags:
                extra = ", ".join(f"`{t}`" for t in info.other_release_tags)
                tags_str = f"{tags_str} (other: {extra})"

            short_digest = info.digest[:19] if info.digest.startswith("sha256:") else info.digest
            built = info.built_date or "—"
            lines.append(
                f"| {link} | {tags_str} | `{short_digest}` | {format_size(info.size_bytes)} | {built} |"
            )
            pinned_lines.append(f"ghcr.io/{owner}/{name}@{info.digest}")

        lines.append("")

    if pinned_lines:
        lines.append("<details>")
        lines.append("<summary>Full pinned digests (SHA-256)</summary>")
        lines.append("")
        lines.append("```text")
        lines.extend(pinned_lines)
        lines.append("```")
        lines.append("")
        lines.append("</details>")
        lines.append("")

    return "\n".join(lines).rstrip() + "\n"


def update_readme(readme_path: pathlib.Path, catalog_md: str) -> None:
    content = readme_path.read_text(encoding="utf-8")
    if START_MARKER not in content or END_MARKER not in content:
        raise RuntimeError(f"{readme_path} must contain {START_MARKER} and {END_MARKER}")

    before, rest = content.split(START_MARKER, 1)
    _, after = rest.split(END_MARKER, 1)
    updated = f"{before}{START_MARKER}\n{catalog_md}{END_MARKER}{after}"
    readme_path.write_text(updated, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Update README.md OCI image catalog from GHCR.")
    parser.add_argument("--owner", required=True, help="Lowercase GHCR owner (e.g. xangelix)")
    parser.add_argument("--readme", default="README.md", help="Path to README.md")
    parser.add_argument("--workers", type=int, default=8, help="Concurrent GHCR queries")
    args = parser.parse_args()

    owner = args.owner.lower()
    actor = os.environ.get("GITHUB_ACTOR")
    token = os.environ.get("GITHUB_TOKEN")

    all_images = [img for _, _, imgs in CATALOG_SECTIONS for img in imgs]
    results: dict[str, ImageInfo] = {}

    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        future_map = {
            pool.submit(inspect_image, owner, name, actor, token): name for name in all_images
        }
        for fut in concurrent.futures.as_completed(future_map):
            name = future_map[fut]
            info = fut.result()
            results[name] = info
            if info.error:
                print(f"WARN {name}: {info.error}", file=sys.stderr)
            elif info.published:
                print(
                    f"OK   {name}: {info.digest[:19]} ({format_size(info.size_bytes)}) tags={','.join(info.matching_tags)}"
                )
            else:
                print(f"SKIP {name}: not yet published")

    published_count = sum(1 for info in results.values() if info.published)
    if published_count == 0:
        print("ERROR: zero images resolved from GHCR; refusing to overwrite README.md", file=sys.stderr)
        return 1

    catalog_md = render_catalog(owner, results)
    update_readme(pathlib.Path(args.readme), catalog_md)
    print(f"Updated {args.readme} with {published_count}/{len(all_images)} published images.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
