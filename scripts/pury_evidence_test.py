"""Run the actual pure Swift evidence projection on the macOS host."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "PurePetsAdmin/Features/Pury/UI/PuryAnswerStudio.swift").read_text()
start = "// MARK: - Evidence Projection"
end = "// MARK: - Evidence Disclosure"
assert start in source and end in source, "Evidence projector missing"
projection = source.split(start, 1)[1].split(end, 1)[0]
integer = source.split("    static func integer(_ raw: String) -> Int? {", 1)[1].split("\n    }", 1)[0]
projection += "\nfunc integer(_ raw: String) -> Int? {" + integer + "\n}\n"
tests = """
assert(integer("١٢") == 12)
assert(integer("0") == 0)
assert(integer(" 12 ") == 12)
assert(integer("1.5") == nil)
assert(integer("unknown 12") == nil)
assert(integer("-1") == nil)
assert(integer("1 2") == nil)
assert(integer("") == nil)
let missing = PuryEvidenceProjection.make(source: nil, reportedCount: nil, quantities: [], inventory: false, failed: false)
assert(!missing.hasSource && missing.reportedCount == nil && missing.missingQuantityCount == nil)
let partial = PuryEvidenceProjection.make(source: "petAccessories", reportedCount: 5, quantities: [0, nil, 12, -1], inventory: true, failed: false)
assert(partial.hasSource && partial.reportedCount == 5 && partial.displayedCount == 4 && partial.missingQuantityCount == 2)
let invalid = PuryEvidenceProjection.make(source: "  ", reportedCount: -1, quantities: [nil], inventory: false, failed: false)
assert(!invalid.hasSource && invalid.reportedCount == nil && invalid.missingQuantityCount == nil)
let failed = PuryEvidenceProjection.make(source: "private", reportedCount: 7, quantities: [1], inventory: true, failed: true)
assert(!failed.hasSource && failed.reportedCount == nil && failed.displayedCount == 0)
let empty = PuryEvidenceProjection.make(source: "orders", reportedCount: 0, quantities: [], inventory: false, failed: false)
assert(empty.hasSource && empty.reportedCount == 0)
print("PASS: five evidence projection and eight quantity parsing scenarios")
"""
with tempfile.TemporaryDirectory() as temp:
    path = Path(temp) / "main.swift"
    path.write_text("import Foundation\n" + projection + tests)
    subprocess.run(["swift", str(path)], check=True)
