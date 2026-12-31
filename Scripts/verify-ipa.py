import plistlib
import subprocess
import sys
import zipfile
import re
from pathlib import Path


def require(condition, reason):
    if not condition:
        raise SystemExit(str(reason))


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def info(bundle):
    return plistlib.loads((bundle / "Info.plist").read_bytes())


def verify(ipa):
    app = ipa.parent / "Payload/Nagi.app"
    meta = info(app)
    require(meta["CFBundleIdentifier"] == "com.nonishiki.nagi", "Wrong bundle ID")
    require(meta["CFBundleShortVersionString"] == "0.6.0", "Wrong release version")
    require(meta["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Wrong SDK")
    require(meta["CFBundleExecutable"] == "Nagi", "Wrong executable")
    require(set(meta["UIDeviceFamily"]) == {1, 2}, "Missing device family")
    require((app / "Assets.car").is_file(), "Missing asset catalog")
    binaries = {app / "Nagi"}
    extensions = list(app.rglob("*.appex"))
    require(len(extensions) == (0 if "-lite-" in ipa.name else 1), "Unexpected extension count")
    for ext in extensions:
        widget = info(ext)
        require(widget["CFBundleIdentifier"] == "com.nonishiki.nagi.live", "Widget identifier")
        require(widget["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension", "Widget type")
        for field in ["CFBundleVersion","CFBundleShortVersionString","CFBundleSupportedPlatforms"]:
            require(widget[field] == meta[field], field)
        binaries.add(ext / widget["CFBundleExecutable"])
    for fw in app.rglob("*.framework"):
        binaries.add(fw / info(fw)["CFBundleExecutable"])
    binaries.update(app.rglob("*.dylib"))
    for binary in binaries:
        require(binary.is_file(), f"Missing {binary}")
        arch = run("xcrun", "lipo", "-archs", binary)
        require(arch == "arm64", f"Unexpected architectures {arch}")
        builds = run("xcrun", "vtool", "-show-build", binary)
        require(re.search(r"platform\s+IOS\b", builds) and "SIMULATOR" not in builds, builds)
        for line in run("xcrun", "otool", "-L", binary).splitlines()[1:]:
            lib = line.strip().split(" (compatibility")[0]
            require("simulator" not in lib.lower(), lib)
            if lib.startswith(("/System/Library/Frameworks/", "/usr/lib/")):
                continue
            paths = {"@rpath": app / "Frameworks", "@loader_path": binary.parent, "@executable_path": app}
            prefix, _, tail = lib.partition("/")
            require(prefix in paths, f"Non-portable dependency {lib}")
            path = (paths[prefix] / tail).resolve()
            require(path.is_relative_to(app.resolve()) and path.is_file(), f"Missing {lib}")
    with zipfile.ZipFile(ipa) as archive:
        require(archive.testzip() is None, "CRC failure")
        names = set(archive.namelist())
        require(all(n == "Payload/" or n.startswith("Payload/Nagi.app/") for n in names), "Unexpected root")
        for path in app.rglob("*"):
            if path.is_file():
                name = path.relative_to(ipa.parent).as_posix()
                require(name in names and archive.getinfo(name).file_size == path.stat().st_size, name)
        require((archive.getinfo("Payload/Nagi.app/Nagi").external_attr >> 16) & 0o111, "Lost executable mode")
    print("Verified device bundle, linked libraries and IPA contents")


if __name__ == "__main__":
    verify(Path(sys.argv[1]).resolve())
