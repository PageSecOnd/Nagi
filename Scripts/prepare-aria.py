"""Apply only to the checksum-pinned 1.37.0 release extraction."""
from pathlib import Path
import re
import sys

src = Path(sys.argv[1]) / "src"
util = src / "util.cc"
code = util.read_text(encoding="utf8")
start = code.index("\n{", code.index("void executeHook("))
end = code.index("\n}\n\n} // namespace", start)
code = code[:start] + "\n{\n  // Nagi: no external commands on iOS." + code[end:]
if "fork(" in code or "execlp(" in code:
    raise SystemExit("Command hook still present")
util.write_text(code, encoding="utf8")
# The bundled fallback daemon implementation forks. No daemon mode on iOS.
(src / "daemon.cc").write_text('extern "C" int daemon(int, int) { return -1; }\n', encoding="utf8")
for f in src.glob("*.cc"):
    if f.name == "daemon.cc":
        continue
    text = f.read_text(encoding="utf8")
    if re.search(r"\bdaemon\s*\(", text):
        text = re.sub(r"\bdaemon\s*\([^()]*\)", "(-1)", text)
        f.write_text(text, encoding="utf8")
