#!/usr/bin/env python3
"""Make the folder that goes to Maestro Sites: scripts/site-bundle.py <new folder>

The host keeps films and pictures in its media library and makes robots.txt and
sitemap.xml itself. So this copies the pages, styles and script, and points every
film and picture at its address in site/media.json. It stops if one is missing.
"""
import json, os, re, sys

SITE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "site")
KEEP = (".html", ".css", ".js", ".svg")
out = sys.argv[1]
if os.path.exists(out):
    sys.exit(f"{out} exists already")
media = json.load(open(os.path.join(SITE, "media.json")))
missing, used = set(), set()


def address(match):
    name = match.group(1)
    if name not in media:
        missing.add(name)
        return match.group(0)
    used.add(name)
    return media[name]


count = 0
for folder, folders, files in os.walk(SITE):
    if folder == SITE:
        folders.remove("assets")
    for f in files:
        if not f.endswith(KEEP):
            continue
        source = os.path.join(folder, f)
        text = open(source, encoding="utf-8").read()
        text = re.sub(r"(?:https://mojopulse\.io)?/assets/([\w./-]+\.\w+)", address, text)
        target = os.path.join(out, os.path.relpath(source, SITE))
        os.makedirs(os.path.dirname(target), exist_ok=True)
        open(target, "w", encoding="utf-8").write(text)
        count += 1
if missing:
    sys.exit("Not in site/media.json: " + ", ".join(sorted(missing)))
print(f"{count} files, {len(used)} films and pictures from the media library")
unused = set(media) - used
if unused:
    print("In site/media.json but not used:", ", ".join(sorted(unused)))
