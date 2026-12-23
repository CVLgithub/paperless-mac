#!/usr/bin/env python3
"""Builds PaperlessCore and runs its unit tests on Linux, and checks the syntax of the app.

The app itself needs AppKit and therefore a Mac. The core only needs a few stand-ins for Apple's
frameworks. They are added to a copy in the work folder; the sources stay as they are.

    python3 scripts/linux_core_tests.py <swift toolchain> <work folder> [swift test arguments]

The toolchain is an unpacked swift.org archive for Ubuntu 24.04 (6.1.x, as in Xcode 16.4). The image
`paperless-mac-swiftdeps` is ubuntu:24.04 with binutils, git, libc6-dev, libgcc-13-dev,
libstdc++-13-dev, zlib1g-dev, libcurl4, libxml2, libsqlite3-0, libncurses6, libedit2 and
libpython3.12t64.
"""
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
IMAGE = "paperless-mac-swiftdeps"
JOBS = "2"

# These check the exact shape of a path. The stand-in for CGPath only knows its points.
MAC_ONLY = ("testArcRunsClockwiseFromTheRight", "testRoundedCornersStayInside")

PACKAGE = """// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "PaperlessCoreLinux", targets: [
    .target(name: "CWebPDecoder", path: "Sources/CWebPDecoder", exclude: ["COPYING", "PATENTS", "README.md"],
            cSettings: [.headerSearchPath(".")]),
    .target(name: "PaperlessCore", dependencies: ["CWebPDecoder"], path: "Sources/PaperlessCore"),
    .testTarget(name: "PaperlessCoreTests", dependencies: ["PaperlessCore"], path: "Tests/PaperlessCoreTests")
])
"""

SHIMS = """import Foundation

public class CGPath {
    public fileprivate(set) var points: [CGPoint] = []
    /// Only the box around the path, which is enough for the tests.
    public func contains(_ point: CGPoint) -> Bool { boundingBoxOfPath.contains(point) }
    public var isEmpty: Bool { points.isEmpty }
    public var boundingBox: CGRect { boundingBoxOfPath }
    public var boundingBoxOfPath: CGRect {
        guard let first = points.first else { return .null }
        var box = CGRect(origin: first, size: .zero)
        for point in points { box = box.union(CGRect(origin: point, size: .zero)) }
        return box
    }
}

public final class CGMutablePath: CGPath {
    public override init() {}
    func move(to point: CGPoint) { points.append(point) }
    func addLine(to point: CGPoint) { points.append(point) }
    func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint) { points.append(end) }
    func addQuadCurve(to end: CGPoint, control: CGPoint) { points.append(end) }
    func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat) { points.append(tangent1End) }
    func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }
    func addEllipse(in rect: CGRect) {
        points += [rect.origin, CGPoint(x: rect.maxX, y: rect.maxY)]
    }
    func addRect(_ rect: CGRect) { addEllipse(in: rect) }
    func addRoundedRect(in rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat) { addEllipse(in: rect) }
    func closeSubpath() {}
}

func CFGetTypeID(_ number: NSNumber) -> Int { String(cString: number.objCType) == "c" ? 1 : 0 }
func CFBooleanGetTypeID() -> Int { 1 }

/// Only distinct and stable, not the real algorithm.
enum SHA256 {
    static func hash(data: Data) -> [UInt8] {
        (0..<4).flatMap { round -> [UInt8] in
            var value: UInt64 = 0xcbf2_9ce4_8422_2325 &+ UInt64(round) &* 0x9e37_79b9_7f4a_7c15
            for byte in data { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
            return (0..<8).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
        }
    }
}
"""

MEMORY_STORE = """public final class KeychainTokenStore: TokenStoreProtocol {
    public static let defaultService = "de.cvl.paperless-mac.token"
    private var tokens: [String: String] = [:]
    public init(service: String = KeychainTokenStore.defaultService) {}
    public func saveToken(_ token: String, forServer serverURL: String) throws { tokens[serverURL] = token }
    public func loadToken(forServer serverURL: String) -> String? { tokens[serverURL] }
    public func deleteToken(forServer serverURL: String) { tokens[serverURL] = nil }
}

"""


def adapt(path: Path, text: str) -> str:
    text = re.sub(r"^import (CoreGraphics|CryptoKit|Security)\n", "import Foundation\n", text, flags=re.M)
    text = "import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n" + text
    if path.name == "KeychainStore.swift":
        text, found = re.subn(
            r"/// Stores Paperless API tokens.*?(?=/// Persists non-secret)", lambda _: MEMORY_STORE, text, flags=re.S
        )
        text = text.replace("OSStatus", "Int32")
        if not found:
            sys.exit("KeychainStore.swift changed, adapt this script")
    return text


def write(path: Path, text: str) -> None:
    """Leaves unchanged files alone, so that only the changed ones are compiled again."""
    if path.exists() and path.read_text() == text:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def main() -> None:
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    toolchain, work = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    copy = work / "core"
    write(copy / "Package.swift", PACKAGE)
    shutil.copytree(ROOT / "Sources/CWebPDecoder", copy / "Sources/CWebPDecoder", dirs_exist_ok=True)
    wanted = {copy / "Sources/PaperlessCore/LinuxShims.swift"}
    write(copy / "Sources/PaperlessCore/LinuxShims.swift", SHIMS)
    for folder in ("Sources/PaperlessCore", "Tests/PaperlessCoreTests"):
        for source in (ROOT / folder).rglob("*.swift"):
            target = copy / source.relative_to(ROOT)
            wanted.add(target)
            write(target, adapt(source, source.read_text()))
        for old in (copy / folder).rglob("*.swift"):
            if old not in wanted:
                old.unlink()

    print("Only checked on a Mac:", ", ".join(MAC_ONLY), flush=True)
    skipped = " ".join(f"--skip {name}" for name in MAC_ONLY)
    command = (
        "set -e; export PATH=/swift/usr/bin:$PATH HOME=/tmp; "
        "(find /repo/Sources/PaperlessMac -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse "
        "&& echo 'Syntax of the app: ok') & syntax=$!; "
        f"cd /work/core; tests=0; swift test -j {JOBS} {skipped} \"$@\" || tests=$?; "
        "wait $syntax; exit $tests"
    )
    sys.exit(subprocess.call([
        "docker", "run", "--rm", "--cpus=2", "--memory=4g", "--name", f"paperless-mac-core-{os.getpid()}",
        "--user", f"{os.getuid()}:{os.getgid()}", "--network", "none",
        "-v", f"{toolchain}:/swift:ro", "-v", f"{ROOT}:/repo:ro", "-v", f"{work}:/work",
        IMAGE, "bash", "-c", command, "bash", *sys.argv[3:],
    ]))


if __name__ == "__main__":
    main()
