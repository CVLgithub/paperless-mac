#!/usr/bin/env python3
"""Finds Swift code that macOS 10.15 Catalina cannot run or never reaches.

Catalina is the only target system, so newer APIs and their availability checks are dead
code. The compiler accepts them behind `#available`, therefore this check looks for them.
"""
import pathlib
import re
import sys

NEWER = r"macOS\s+(?:1[1-9]|[2-9]\d|10\.1[6-9])"

RULES = [
    (r"#(?:un)?available\s*\([^)]*" + NEWER, "Prüfung auf macOS 11 oder neuer"),
    (r"@available\s*\([^)]*" + NEWER, "Code für macOS 11 oder neuer"),
    (r"\bawait\b|\basync\s+(?:throws|let)\b|\)\s*async\b|\basync\s*->", "Swift Concurrency"),
    (r"\bTask\s*(?:\.\s*detached\s*)?(?:\([^)]*\)\s*)?\{|\bactor\s+[A-Z]\w*\s*[:{]|@MainActor\b", "Swift Concurrency"),
    (r"\bsystemSymbolName\b|\bSymbolConfiguration\b", "SF Symbols"),
    (r"\bimport\s+UniformTypeIdentifiers\b", "UniformTypeIdentifiers"),
]


def without_comments(text):
    """Replaces comments and string contents by spaces; line numbers stay the same."""
    pattern = r'//[^\n]*|/\*.*?\*/|"""(?:\\.|.)*?"""|"(?:\\.|[^"\\\n])*"'
    return re.sub(pattern, lambda m: re.sub(r"[^\n]", " ", m.group()), text, flags=re.S)


def findings(text):
    code = without_comments(text)
    for pattern, reason in RULES:
        for match in re.finditer(pattern, code):
            yield code.count("\n", 0, match.start()) + 1, reason


SAMPLES = [
    ("if #available(macOS 11.0, *) { }", True),
    ("@available(macOS 12, *) func a() {}", True),
    ("guard #available(iOS 14, macOS 11, *) else { return }", True),
    ("func load() async throws -> Int { 1 }", True),
    ("let x = await load()", True),
    ("Task { load() }", True),
    ("actor Store { }", True),
    ("NSImage(systemSymbolName: name, accessibilityDescription: nil)", True),
    ("if #available(macOS 10.15, *) { }", False),
    ("DispatchQueue.main.async { }", False),
    ("queue(for: x).async { }", False),
    ("// NSImage(systemSymbolName:) needs macOS 11", False),
    ("let task = PaperlessTask(id: 1)", False),
]


def main():
    for sample, expected in SAMPLES:
        if any(findings(sample)) != expected:
            sys.exit(f"Die Prüfung selbst ist falsch: {sample}")

    root = pathlib.Path(__file__).resolve().parent.parent
    count = 0
    for folder in ("Sources", "Tests"):
        for path in sorted((root / folder).rglob("*.swift")):
            for line, reason in findings(path.read_text(encoding="utf-8")):
                name = path.relative_to(root)
                print(f"::error file={name},line={line}::{reason}; Ziel ist nur macOS 10.15")
                count += 1
    if count:
        sys.exit(f"{count} Stellen laufen nicht unter macOS 10.15.")
    print("Kein Code für neuere Systeme gefunden.")


if __name__ == "__main__":
    main()
