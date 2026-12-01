"""Advance a platform feed only after the installer has been verified on the mirror."""

import base64
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

MANIFEST_FILE = "latest.json"
MANIFEST_BRANCH = "refs/heads/main"
TARGET_SUFFIX = {"android": ".apk", "macos": ".zip", "windows": ".exe"}
SEMVER = re.compile(r"(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})")


def update_version(platform, data):
    if platform == "android":
        number = data["versionCode"]
        if type(number) is not int or not 0 < number <= 2_100_000_000:
            raise RuntimeError("Invalid Android versionCode.")
        return number
    version = data["version"]
    if not isinstance(version, str) or not SEMVER.fullmatch(version):
        raise RuntimeError("Invalid desktop release version.")
    return tuple(map(int, version.split(".")))


def windows_signature(version, sha512_hex):
    key = os.environ.get("BOTONE_WINDOWS_UPDATE_SIGNING_KEY")
    if not key:
        raise RuntimeError("The Windows update signing key is missing.")
    trusted = Path(__file__).with_name("windows-update-public.pem").read_bytes()
    with TemporaryDirectory(prefix="sign-update-") as directory:
        # OpenSSL's Ed25519 operation requires a seekable file for its message.
        message = Path(directory) / "message"
        message.write_text(f"botone-windows-update-v1\n{version}\n{sha512_hex}\n")
        public = subprocess.run(
            ["openssl", "pkey", "-pubout"], input=key.encode(), capture_output=True,
        )
        if public.returncode or public.stdout != trusted:
            raise RuntimeError("The Windows signing key does not match the bundled public key.")
        result = subprocess.run(
            ["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", "/dev/stdin", "-in", str(message)],
            input=key.encode(), capture_output=True,
        )
        if result.returncode:
            raise RuntimeError("Windows update signing failed.")
        return base64.b64encode(result.stdout).decode()


def build_feed(platform, tag, metadata, installers):
    update_version(platform, metadata)
    [(asset, sha512)] = [
        (asset, sha512) for asset, sha512 in installers
        if Path(asset["name"]).suffix == TARGET_SUFFIX[platform]
    ]
    name = asset["name"]
    release_url = f"https://gitcode.com/foxtwobao/botone/releases/download/{tag}"
    url = f"{release_url}/{name}"
    version = metadata["version"]
    if not SEMVER.fullmatch(version):
        raise RuntimeError("Invalid release version.")
    if platform != "android" and f"-{version}." not in name and f"-{version}-" not in name:
        raise RuntimeError("The desktop installer does not match its declared version.")
    installer = asset
    feed = {
        "version": version, "url": url, "size": asset["size"],
        "format": TARGET_SUFFIX[platform][1:], "sha256": asset["digest"].removeprefix("sha256:"),
    }
    if platform == "android":
        feed["versionCode"] = metadata["versionCode"]
        feed["verification"] = {"kind": "android-apk"}
    else:
        feed["sha512"] = base64.b64encode(sha512).decode()
        if platform == "macos":
            if not name.endswith("-universal-mac.zip"):
                raise RuntimeError("The stable macOS feed requires a universal ZIP.")
            [installer] = [item for item, _ in installers if item["name"].endswith(".dmg")]
            if not installer["name"].endswith(f"-{version}-universal.dmg"):
                raise RuntimeError("The macOS DMG does not match its declared universal release.")
            feed["verification"] = {"kind": "electron-macos"}
        else:
            signature = windows_signature(version, sha512.hex())
            feed["botoneSignature"] = signature
            feed["verification"] = {"kind": "botone-ed25519", "signature": signature}
    feed.update({
        "downloadUrl": f"{release_url}/{installer['name']}", "downloadSize": installer["size"],
        "downloadFormat": Path(installer["name"]).suffix[1:],
        "downloadSha256": installer["digest"].removeprefix("sha256:"),
    })
    return feed


def publish_feed(platform, feed, remote, git_env):
    version = update_version(platform, feed)
    env = dict(
        git_env,
        GIT_AUTHOR_NAME="github-actions[bot]",
        GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com",
        GIT_COMMITTER_NAME="github-actions[bot]",
        GIT_COMMITTER_EMAIL="41898282+github-actions[bot]@users.noreply.github.com",
    )
    with TemporaryDirectory(prefix="botone-update-feed-") as directory:
        def git(*args, data=None):
            return subprocess.check_output(
                ["git", "-c", "credential.helper=", "-c", "user.useConfigOnly=true", *args],
                cwd=directory, env=env, input=data, stderr=subprocess.DEVNULL,
            ).strip()

        def remote_head():
            output = git("ls-remote", "--heads", remote, MANIFEST_BRANCH)
            return output.split()[0].decode() if output else None

        git("init", "--quiet")
        for attempt in range(4):
            if remote_head() is None:
                raise RuntimeError("GitCode main must exist before publishing an update.")
            git("fetch", "--depth=1", "--no-tags", remote, MANIFEST_BRANCH)
            parent = git("rev-parse", "FETCH_HEAD").decode()
            manifest = {}
            if git("ls-tree", parent, "--", MANIFEST_FILE):
                manifest = json.loads(git("show", f"{parent}:{MANIFEST_FILE}"))
            current = manifest.get(platform)
            if current is not None:
                current_version = update_version(platform, current)
                if current_version > version or current == feed:
                    return
                if current_version == version:
                    if any(feed.get(key) != value for key, value in current.items()):
                        raise RuntimeError("This update version is already published. Use a higher version.")
            manifest.update({"schemaVersion": 1, "product": "botone", "channel": "production"})
            manifest[platform] = feed
            content = json.dumps(manifest, indent=2, sort_keys=True).encode() + b"\n"
            blob = git("hash-object", "-w", "--stdin", data=content)
            git("read-tree", parent)
            git("update-index", "--add", "--cacheinfo", f"100644,{blob.decode()},{MANIFEST_FILE}")
            tree = git("write-tree")
            git("var", "GIT_AUTHOR_IDENT")
            git("var", "GIT_COMMITTER_IDENT")
            commit = git("commit-tree", tree.decode(), "-p", parent, "-m", f"Publish {platform} update")
            expected = b"github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>"
            identities = git("show", "-s", "--format=%an <%ae>%n%cn <%ce>", commit.decode())
            if identities.splitlines() != [expected, expected]:
                raise RuntimeError("Unexpected publisher Git identity.")
            try:
                git("push", remote, f"{commit.decode()}:{MANIFEST_BRANCH}")
            except subprocess.CalledProcessError:
                # Another completed release can have advanced the shared file in the meantime.
                if attempt == 3 or remote_head() == parent:
                    raise RuntimeError("Could not publish latest.json to GitCode main. Check branch access or retry.") from None
            else:
                print(f"Published {platform} in {MANIFEST_FILE}.", flush=True)
                return
