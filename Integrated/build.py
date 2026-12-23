import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "boringNotch.xcodeproj"
SOURCE = ROOT / "boringNotch"
BUILD = ROOT / "build" / "integrated"
DOWNLOADS = BUILD / "downloads"
DEPS = BUILD / "deps"
MODULES = BUILD / "modules"
APP = "AI Notch Monitor"
IDENTIFIER = "local.ainotch.boringnotch"
HELPER = "BoringNotchXPCHelper"
SDK = Path(os.environ.get("SDKROOT") or "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk")
if not SDK.exists() and not os.environ.get("SDKROOT"):
    SDK = Path(subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip())
COMPILER = ["swiftc", "-sdk", SDK, "-target", platform.machine() + "-apple-macos14",
            "-swift-version", "5", "-module-cache-path", BUILD / "cache"]
PACKAGES = {
    "asyncxpcconnection": "AsyncXPCConnection",
    "defaults": "Defaults",
    "keyboardshortcuts": "KeyboardShortcuts",
    "launchatlogin-modern": "LaunchAtLogin",
    "lottie": "Lottie",
    "macrovisionkit": "MacroVisionKit",
    "skylightwindow": "SkyLightWindow",
    "swiftui-introspect": "SwiftUIIntrospect",
}


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT)


def fetch(url, destination, digest):
    if not destination.exists():
        destination.parent.mkdir(parents=True, exist_ok=True)
        part = destination.with_suffix(".part")
        run("curl", "-fsSL", "--proto", "=https", "--retry", "2", url, "-o", part)
        part.replace(destination)
    if hashlib.sha256(destination.read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Checksum mismatch: {destination}")


def dependencies():
    lock = PROJECT / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    pins = {pin["identity"]: pin for pin in json.loads(lock.read_text())["pins"]}
    hashes = json.loads((ROOT / "Integrated/checksums.json").read_text())
    for package, module in PACKAGES.items():
        pin = pins["lottie-spm" if package == "lottie" else package]
        repo = pin["location"].removeprefix("https://github.com/").removesuffix(".git")
        revision = pin["state"]["revision"]
        target = DEPS / package
        if module == "Lottie":
            if not target.exists():
                run("git", "clone", "--filter=blob:none", "--sparse", "--depth", "1",
                    "--branch", pin["state"]["version"], "https://github.com/airbnb/lottie-ios.git", target)
                run("git", "-C", target, "sparse-checkout", "set", "Sources")
            commit = subprocess.check_output(["git", "-C", target, "rev-parse", "HEAD"], text=True).strip()
            if commit != "a004050748dc197c56256a14dca49a035d74726c":
                raise SystemExit("Unexpected Lottie revision")
            run("git", "-C", target, "diff", "--exit-code", "HEAD", "--", "Sources")
        elif module == "SkyLightWindow":
            for filename, digest in hashes[package].items():
                path = f"Sources/SkyLightWindow/{filename}"
                fetch(f"https://raw.githubusercontent.com/{repo}/{revision}/{path}", target / path, digest)
        else:
            archive = DOWNLOADS / (package + ".tgz")
            fetch(f"https://codeload.github.com/{repo}/tar.gz/{revision}", archive, hashes[package])
            target.mkdir(parents=True, exist_ok=True)
            run("tar", "-xzf", archive, "--strip-components=1", "-C", target)
        folder = target / "Sources"
        if (folder / module).is_dir():
            folder /= module
        print("Building", module, flush=True)
        library = MODULES / f"lib{module}.a"
        run(*COMPILER, "-parse-as-library", "-emit-module", "-emit-library", "-static",
            "-module-name", module, "-emit-module-path", MODULES / f"{module}.swiftmodule",
            "-whole-module-optimization", *sources(folder, module), "-o", library)


def sources(folder, module):
    staging = BUILD / "sources" / module
    staging.mkdir(parents=True, exist_ok=True)
    for source in sorted(folder.rglob("*.swift")):
        if source.name in {"SoftwareUpdater.swift", "StatusBarMenu.swift", "BottomRoundedRectangle.swift",
                           "Clipboard+Content.swift", "Logger.swift"} and folder == SOURCE:
            continue
        original = source.read_text()
        code = re.sub(r"^#Preview \{.*?^\}", "", original, flags=re.MULTILINE | re.DOTALL)
        if module == "KeyboardShortcuts":
            code = code.replace("bundle: .module", 'tableName: "KeyboardShortcuts", bundle: .main')
        if folder == SOURCE:
            code = code.replace("Image(.github)", 'Image("Github")').replace("Image(.chrome)", 'Image("chrome")')
        if code == original:
            yield source
        else:
            generated = staging / source.name
            generated.write_text(code)
            yield generated


def resources(destination):
    assets = SOURCE / "Assets.xcassets"
    for catalog in assets.glob("*.imageset"):
        images = json.loads((catalog / "Contents.json").read_text())["images"]
        files = [catalog / image["filename"] for image in images if "filename" in image]
        if files:
            shutil.copyfile(files[0], destination / (catalog.stem + files[0].suffix))
    icons = BUILD / "AppIcon.iconset"
    icons.mkdir(exist_ok=True)
    catalog = assets / "AppIcon.appiconset"
    for image in json.loads((catalog / "Contents.json").read_text())["images"]:
        scale = "@2x" if image["scale"] == "2x" else ""
        shutil.copyfile(catalog / image["filename"], icons / f"icon_{image['size']}{scale}.png")
    icon = BUILD / "AppIcon.icns"
    if not icon.exists():
        run("iconutil", "-c", "icns", icons, "-o", icon)
    shutil.copyfile(icon, destination / icon.name)
    shutil.copyfile(DEPS / "lottie/LICENSE", destination / "Lottie-LICENSE")
    strings = json.loads((SOURCE / "Localizable.xcstrings").read_text())["strings"]
    translations = {}
    for key, entry in strings.items():
        for locale, localized in entry.get("localizations", {}).items():
            if "stringUnit" in localized:
                translations.setdefault(locale, {})[key] = localized["stringUnit"]["value"]
    for locale, values in translations.items():
        folder = destination / f"{locale}.lproj"
        folder.mkdir(exist_ok=True)
        (folder / "Localizable.strings").write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
    for table in (DEPS / "keyboardshortcuts/Sources/KeyboardShortcuts/Localization").glob("*.lproj/*.strings"):
        folder = destination / table.parent.name
        folder.mkdir(exist_ok=True)
        shutil.copyfile(table, folder / "KeyboardShortcuts.strings")
    for item in [SOURCE / "boring.m4a", ROOT / "LICENSE", ROOT / "THIRD_PARTY_LICENSES",
                 ROOT / "mediaremote-adapter/MediaRemoteAdapterTestClient", ROOT / "mediaremote-adapter/mediaremote-adapter.pl"]:
        shutil.copy(item, destination)


def info(contents, name, identifier, kind, values):
    values.update(CFBundleIdentifier=identifier, CFBundleName=name, CFBundleExecutable=name,
                  CFBundleDisplayName=name, CFBundlePackageType=kind, CFBundleVersion="271",
                  CFBundleShortVersionString="1.0.0", CFBundleDevelopmentRegion="en",
                  CFBundleInfoDictionaryVersion="6.0", LSMinimumSystemVersion="14.0")
    (contents / "Info.plist").write_bytes(plistlib.dumps(values))


def package(stage, destination=ROOT / "build"):
    # Keep one signing identity across updates so macOS can recognize privacy grants.
    identity = os.environ.get("BORING_NOTCH_SIGN_IDENTITY", "-").strip()
    if not identity:
        raise SystemExit("Set BORING_NOTCH_SIGN_IDENTITY to a code signing identity or unset it for ad hoc signing.")
    if identity == "-":
        print("Ad hoc signing. An updated build may need fresh Accessibility approval.", flush=True)
    sign = ["codesign", "--force", "--sign", identity]
    app = stage / (APP + ".app")
    contents = app / "Contents"
    frameworks = contents / "Frameworks"
    helper = contents / "XPCServices" / (HELPER + ".xpc")
    for directory in [contents / "MacOS", contents / "Resources", frameworks, helper / "Contents/MacOS"]:
        directory.mkdir(parents=True)

    info(helper / "Contents", HELPER, IDENTIFIER + "." + HELPER, "XPC!",
         plistlib.loads((ROOT / HELPER / "Info.plist").read_bytes()))
    run(*COMPILER, "-module-name", HELPER, *sorted((ROOT / HELPER).glob("*.swift")),
        "-o", helper / "Contents/MacOS" / HELPER)
    run(*sign, helper)

    settings = plistlib.loads((SOURCE / "Info.plist").read_bytes())
    settings = {key: value for key, value in settings.items() if not key.startswith("SU")}
    settings.update(LSUIElement=True, CFBundleIconFile="AppIcon.icns",
                    NSAppleEventsUsageDescription="Control playback in Spotify and Music from the notch.",
                    NSCalendarsFullAccessUsageDescription="Show upcoming events in the calendar tab.",
                    NSRemindersFullAccessUsageDescription="Show reminders alongside your calendar events.",
                    NSCameraUsageDescription="Show a camera preview when you turn on the mirror.")
    info(contents, APP, IDENTIFIER, "APPL", settings)
    resources(contents / "Resources")
    adapter = frameworks / "MediaRemoteAdapter.framework"
    shutil.copytree(ROOT / "mediaremote-adapter" / adapter.name, adapter, symlinks=True)
    run(*sign, adapter)

    print("Building", APP, flush=True)
    run(*COMPILER, "-module-name", "Boring_Notch", "-parse-as-library", "-whole-module-optimization",
        "-I", MODULES, "-L", MODULES, *["-l" + module for module in PACKAGES.values()],
        "-F", frameworks, "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        *sources(SOURCE, "Boring_Notch"), "-o", contents / "MacOS" / APP)
    permissions = plistlib.loads((SOURCE / "boringNotch.entitlements").read_bytes())
    permissions.pop("com.apple.security.temporary-exception.mach-lookup.global-name", None)
    entitlements = stage / "Local.entitlements"
    entitlements.write_bytes(plistlib.dumps(permissions))
    run(*sign, "--entitlements", entitlements, app)
    run("codesign", "--verify", "--deep", "--strict", app)
    output = destination / app.name
    run("ditto", "-c", "-k", "--norsrc", "--keepParent", app, output.with_suffix(".zip"))
    run("ditto", app, output)
    run("codesign", "--verify", "--deep", output)
    print(output)


if __name__ == "__main__":
    MODULES.mkdir(parents=True, exist_ok=True)
    dependencies()
    with tempfile.TemporaryDirectory() as directory:
        package(Path(directory))
