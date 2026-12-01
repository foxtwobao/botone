"""Advance a platform feed only after the installer has been verified on the mirror."""

import base64
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

FEED_FILES = {"android": "android.json", "macos": "latest-mac.yml", "windows": "latest.yml"}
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
    url = f"https://gitcode.com/foxtwobao/botone/releases/download/{tag}/{name}"
    if platform == "android":
        return {
            "versionCode": metadata["versionCode"], "size": asset["size"],
            "sha256": asset["digest"].removeprefix("sha256:"), "url": url,
        }
    version = metadata["version"]
    if f"-{version}." not in name and f"-{version}-" not in name:
        raise RuntimeError("The desktop installer does not match its declared version.")
    if platform == "macos" and not name.endswith("-universal-mac.zip"):
        raise RuntimeError("The stable macOS feed requires a universal ZIP.")
    feed = {
        "version": version,
        "files": [{"url": url, "size": asset["size"], "sha512": base64.b64encode(sha512).decode()}],
    }
    if platform == "windows":
        feed["botoneSignature"] = windows_signature(version, sha512.hex())
    return feed


def publish_feed(platform, feed, remote, git_env):
    filename = FEED_FILES[platform]
    ref = f"refs/heads/updates-{platform}"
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

        git("init", "--quiet")
        exists = git("ls-remote", "--heads", remote, ref)
        if exists:
            git("fetch", "--no-tags", remote, ref)
            current = json.loads(git("show", f"FETCH_HEAD:{filename}"))
            current_version = update_version(platform, current)
            if current_version > version or current == feed:
                return
            if current_version == version:
                raise RuntimeError("This update version is already published. Use a higher version.")
        blob = git("hash-object", "-w", "--stdin", data=json.dumps(feed, indent=2).encode() + b"\n")
        tree = git("mktree", data=b"100644 blob " + blob + b"\t" + filename.encode() + b"\n")
        git("var", "GIT_AUTHOR_IDENT")
        git("var", "GIT_COMMITTER_IDENT")
        parents = ("-p", "FETCH_HEAD") if exists else ()
        commit = git("commit-tree", tree.decode(), *parents, "-m", f"Publish {platform} update")
        git("push", remote, f"{commit.decode()}:{ref}")
        print(f"Published {platform} update feed.", flush=True)
