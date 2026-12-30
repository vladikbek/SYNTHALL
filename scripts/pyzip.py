"""Package trusted modules. Keep host or build-machine site packages out."""

from pathlib import Path
import sys
import zipfile

source = Path(sys.argv[1]) / "Lib"
dest = Path(sys.argv[2])
app = Path(__file__).resolve().parents[1] / "python"
dest.parent.mkdir(exist_ok=True, parents=True)
with zipfile.ZipFile(dest, "w") as archive:
    guide = app.parent / "docs" / "designer.md"
    archive.writestr(zipfile.ZipInfo(guide.name), guide.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
    # Use source modules, so the build Python need not match embedded CPython.
    for root in (source, app):
        for path in sorted(root.rglob("*.py")):
            relative = path.relative_to(root)
            if (
                root == source
                and len(relative.parts) > 1
                and relative.parts[0]
                not in {
                    "collections",
                    "pathlib",
                    "encodings",
                    "json",
                    "re",
                    "importlib",
                    "concurrent",
                    "urllib",
                }
            ):
                continue
            if root == source and (
                relative.parts[0] in ("antigravity.py", "this.py", "webbrowser.py", "turtle.py")
                or "test" in relative.parts
            ):
                continue
            info = zipfile.ZipInfo(relative.as_posix())
            archive.writestr(info, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
