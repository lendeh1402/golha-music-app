#!/usr/bin/env python3
"""Check all unique remote audio URLs in lib/main.dart without downloading full tracks."""
import concurrent.futures
import csv
import json
import os
import re
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit, unquote, quote
from difflib import get_close_matches
from collections import defaultdict
from pathlib import Path

source = Path("lib/main.dart").read_text(encoding="utf-8")
bases = {name: value for name, value in re.findall(
    r"const String (\w+)\s*=\s*['\"]([^'\"]+)['\"]\s*;", source
)}
entries = []
for match in re.finditer(r"GolhaTrack\((.*?)\n\s*\),", source, re.S):
    block = match.group(1)
    def field(name):
        found = re.search(r"\b" + re.escape(name) + r":\s*['\"]([^'\"]*)['\"]", block)
        return found.group(1) if found else ""
    album, title, raw_url = field("albumName"), field("title"), field("url")
    if not raw_url or not album:
        continue
    url = raw_url
    for name, value in bases.items():
        url = url.replace("$" + name, value)
    entries.append({"album": album, "title": title, "url": url})

by_url = defaultdict(list)
for item in entries:
    by_url[item["url"]].append(item)
urls = sorted(by_url)

def check(url):
    last_error = ""
    for attempt in range(3):
        try:
            request = urllib.request.Request(
                url, headers={"Range": "bytes=0-0", "User-Agent": "Golha-Audio-Link-Audit/1.0"}
            )
            with urllib.request.urlopen(request, timeout=22) as response:
                status, final_url = response.status, response.geturl()
                content_type = response.headers.get("Content-Type", "")
                response.read(1)
                result = "OK" if 200 <= status < 300 else "HTTP_ERROR"
                return {"url": url, "status": status, "result": result,
                        "final_url": final_url, "content_type": content_type, "error": ""}
        except urllib.error.HTTPError as exc:
            code, final_url = exc.code, exc.geturl()
            if code in (404, 410):
                return {"url": url, "status": code, "result": "MISSING",
                        "final_url": final_url, "content_type": "", "error": str(exc)}
            if code in (401, 403):
                return {"url": url, "status": code, "result": "ACCESS_DENIED",
                        "final_url": final_url, "content_type": "", "error": str(exc)}
            last_error = f"HTTP {code}: {exc.reason}"
            if code < 500 and code != 429:
                return {"url": url, "status": code, "result": "HTTP_ERROR",
                        "final_url": final_url, "content_type": "", "error": last_error}
        except Exception as exc:
            last_error = f"{type(exc).__name__}: {exc}"
        if attempt < 2:
            time.sleep(1.5 * (attempt + 1))
    return {"url": url, "status": "", "result": "UNREACHABLE",
            "final_url": "", "content_type": "", "error": last_error}

results = []
with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
    futures = [pool.submit(check, url) for url in urls]
    for future in concurrent.futures.as_completed(futures):
        results.append(future.result())
results.sort(key=lambda x: (x["result"] != "MISSING", x["result"], x["url"]))

rows = []
for result in results:
    for track in by_url[result["url"]]:
        rows.append({
            "album": track["album"], "title": track["title"], "url": result["url"],
            "status": result["status"], "result": result["result"],
            "final_url": result["final_url"], "content_type": result["content_type"],
            "error": result["error"],
        })
with open("audio-link-audit.csv", "w", newline="", encoding="utf-8-sig") as file:
    writer = csv.DictWriter(file, fieldnames=list(rows[0].keys()) if rows else
        ["album", "title", "url", "status", "result", "final_url", "content_type", "error"])
    writer.writeheader()
    writer.writerows(rows)

counts = defaultdict(int)
for result in results:
    counts[result["result"]] += 1

# For Internet Archive 404s, inspect item metadata to find the actual stored filenames.
archive_files = defaultdict(set)
for url in urls:
    parts = [unquote(x) for x in urlsplit(url).path.strip("/").split("/")]
    if len(parts) >= 3 and parts[0] == "download":
        archive_files[parts[1]].add(parts[2])
    elif len(parts) >= 4 and parts[0] == "0" and parts[1] == "items":
        archive_files[parts[2]].add(parts[3])

def inspect_archive_item(identifier):
    api = "https://archive.org/metadata/" + quote(identifier, safe="")
    try:
        req = urllib.request.Request(api, headers={"User-Agent": "Golha-Audio-Link-Audit/1.0"})
        with urllib.request.urlopen(req, timeout=25) as response:
            data = json.loads(response.read().decode("utf-8"))
        names = [item.get("name", "") for item in data.get("files", []) if item.get("name")]
        folded = {name.casefold(): name for name in names}
        requested = []
        for filename in sorted(archive_files[identifier]):
            exact = filename in names
            case_match = folded.get(filename.casefold())
            similar = get_close_matches(filename, names, n=5, cutoff=0.55) if not exact and not case_match else []
            requested.append({
                "requested": filename, "exact_match": exact,
                "case_insensitive_match": case_match, "similar_names": similar,
            })
        return {"identifier": identifier, "metadata_status": "OK",
                "file_count": len(names), "files": names,
                "requested_files": requested, "error": ""}
    except Exception as exc:
        return {"identifier": identifier, "metadata_status": "ERROR",
                "file_count": 0, "requested_files": [], "error": f"{type(exc).__name__}: {exc}"}

with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
    metadata_results = list(pool.map(inspect_archive_item, sorted(archive_files)))

report = {
    "track_entries": len(entries), "unique_audio_urls_tested": len(urls),
    "duplicate_url_references": len(entries) - len(urls),
    "results_by_status": dict(counts), "results": results,
    "archive_item_metadata": metadata_results,
}
Path("audio-link-audit.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
summary = ["## Golha audio-link audit", f"- Track entries: **{len(entries)}**",
           f"- Unique URLs tested: **{len(urls)}**",
           f"- Duplicate URL references: **{len(entries) - len(urls)}**"]
summary += [f"- {key}: **{counts[key]}**" for key in sorted(counts)]
summary += ["", "Archive.org item metadata was also checked for requested filenames.",
            "Detailed results are attached as audio-link-audit.csv and audio-link-audit.json."]
output = "\n".join(summary) + "\n"
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as file:
        file.write(output)
print(output)
