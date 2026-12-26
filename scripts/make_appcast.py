#!/usr/bin/env python3
"""Signs the ZIP of an app and writes the signed list of updates (appcast.xml) that installed apps read.

The private key comes from the environment variable SPARKLE_PRIVATE_KEY and is only handed on over stdin.
"""
import argparse
import email.utils
import html
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def notes_as_html(markdown):
    """Headings, lists and paragraphs, with bold text and code. Links stay plain text."""
    def inline(text):
        text = html.escape(text, quote=False)
        text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
        return re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)

    lines, in_list = [], False
    for line in markdown.splitlines():
        line = line.strip()
        if not line:
            continue
        item = re.match(r"[-*]\s+(.*)", line)
        heading = re.match(r"(#+)\s+(.*)", line)
        if bool(item) != in_list:
            lines.append("<ul>" if item else "</ul>")
            in_list = bool(item)
        if item:
            lines.append(f"<li>{inline(item[1])}</li>")
        elif heading:
            level = min(len(heading[1]) + 1, 4)
            lines.append(f"<h{level}>{inline(heading[2])}</h{level}>")
        else:
            lines.append(f"<p>{inline(line)}</p>")
    if in_list:
        lines.append("</ul>")
    return "\n".join(lines)


def appcast(info, url, signature, length, notes):
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    description = notes_as_html(notes).replace("]]>", "]]&gt;")
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="{SPARKLE}">
  <channel>
    <title>Paperless</title>
    <language>de</language>
    <item>
      <title>Version {html.escape(version)}</title>
      <pubDate>{email.utils.formatdate()}</pubDate>
      <sparkle:version>{html.escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{info["LSMinimumSystemVersion"]}</sparkle:minimumSystemVersion>
      <description><![CDATA[{description}]]></description>
      <enclosure url="{html.escape(url)}" length="{length}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
    </item>
  </channel>
</rss>
"""


def newest_build(path):
    item = ElementTree.parse(path).find("channel/item")
    return (
        int(item.findtext(f"{{{SPARKLE}}}version")),
        item.findtext(f"{{{SPARKLE}}}shortVersionString"),
    )


def check_newer(info, previous):
    """Sparkle compares build numbers only. If the number was not raised, nobody would get the update."""
    build, version = int(info["CFBundleVersion"]), info["CFBundleShortVersionString"]
    old_build, old_version = newest_build(previous)
    if build < old_build or (build == old_build and version != old_version):
        sys.exit(f"Build {build} ({version}) is not newer than build {old_build} ({old_version}). "
                 "Raise APP_BUILD_NUMBER in scripts/package_app.sh.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=pathlib.Path, required=True)
    parser.add_argument("--zip", type=pathlib.Path, required=True)
    parser.add_argument("--url", required=True, help="where the ZIP can be downloaded")
    parser.add_argument("--notes", type=pathlib.Path, required=True)
    parser.add_argument("--previous", type=pathlib.Path, help="appcast.xml of the newest release")
    parser.add_argument("--output", type=pathlib.Path, required=True)
    options = parser.parse_args()

    key = os.environ.pop("SPARKLE_PRIVATE_KEY", "").strip()
    if not key:
        sys.exit("SPARKLE_PRIVATE_KEY is missing.")
    info = plistlib.loads((options.app / "Contents/Info.plist").read_bytes())
    if options.previous:
        check_newer(info, options.previous)

    tool = next((ROOT / ".build/artifacts").glob("*/Sparkle/bin/sign_update"), None)
    if not tool:
        sys.exit("sign_update of Sparkle not found; build the app first.")

    def sign(path, *flags):
        command = [str(tool), "--ed-key-file", "-", *flags, str(path)]
        result = subprocess.run(command, input=key + "\n", text=True, stdout=subprocess.PIPE)
        if result.returncode:
            # Its messages may repeat the key.
            sys.exit(f"sign_update failed for {path.name}. Is SPARKLE_PRIVATE_KEY complete?")
        return result.stdout.strip()

    signature = sign(options.zip, "-p")
    subprocess.run(
        ["swift", str(ROOT / "scripts/update_key.swift"), "check", info["SUPublicEDKey"], signature, str(options.zip)],
        check=True,
    )
    options.output.write_text(
        appcast(info, options.url, signature, options.zip.stat().st_size, options.notes.read_text(encoding="utf-8")),
        encoding="utf-8",
    )
    ElementTree.parse(options.output)
    sign(options.output)
    sign(options.output, "--verify")
    print(f"{options.output}: version {info['CFBundleShortVersionString']}, build {info['CFBundleVersion']}")


if __name__ == "__main__":
    main()
