#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

# Refresh Tuist external-dependency metadata when local package dependencies change.
mise exec -- tuist install --skip-update
mise exec -- tuist generate --no-open

# Xcode 27 requires macOS 12 or newer, including for generated dependency
# resource bundles. Keep newer package deployment targets unchanged.
python3 - <<'PY'
from pathlib import Path
import re

projects = Path("Tuist/.build/tuist-derived/Projects")
for project in projects.glob("*/*.xcodeproj/project.pbxproj"):
    content = project.read_text()
    content = re.sub(
        r"(MACOSX_DEPLOYMENT_TARGET = )(?:10|11)(?:\.\d+)*;",
        r"\g<1>12.0;",
        content,
    )
    project.write_text(content)
PY
