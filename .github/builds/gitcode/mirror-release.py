"""Copy an immutable BotONE installer release from GitHub to GitCode."""

import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote, urlencode, urlsplit
from urllib.request import Request, urlopen

REPOSITORY = "foxtwobao/botone"
GITCODE_GIT = f"https://gitcode.com/{REPOSITORY}.git"
RELEASES_API = f"https://api.gitcode.com/api/v5/repos/{REPOSITORY}/releases"
EXTENSIONS = {"android": {".apk"}, "macos": {".dmg", ".zip"}, "windows": {".exe"}}


def request(url, *, method="GET", data=None, headers=None):
    return urlopen(Request(url, data=data, headers=headers or {}, method=method), timeout=90)


def gitcode_json(path, token, *, payload=None, query=None, missing_ok=False):
    params = urlencode({**(query or {}), "access_token": token})
    method = "POST" if payload is not None else "GET"
    data = json.dumps(payload).encode() if payload is not None else None
    try:
        with request(
            f"{RELEASES_API}{path}?{params}",
            method=method,
            data=data,
            headers={"Content-Type": "application/json"},
        ) as response:
            return json.load(response)
    except HTTPError as error:
        if missing_ok and error.code == 404:
            return None
        raise RuntimeError(f"GitCode Release API {method} failed (HTTP {error.code}).") from None


def installer_assets(release, platform):
    assets = [
        asset for asset in release["assets"]
        if Path(asset["name"]).suffix in EXTENSIONS[platform]
    ]
    names = {asset["name"] for asset in assets}
    if {Path(name).suffix for name in names} != EXTENSIONS[platform]:
        raise RuntimeError("The GitHub release is missing expected installer files.")
    if len(names) != len(assets) or any(
        not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name) for name in names
    ):
        raise RuntimeError("The GitHub release has invalid installer file names.")
    for asset in assets:
        if asset["state"] != "uploaded" or not re.fullmatch(
            r"sha256:[0-9a-f]{64}", asset.get("digest") or ""
        ):
            raise RuntimeError(f"GitHub has no verified digest for {asset['name']}.")
    return assets


def push_tag(tag, username, token):
    ref = f"refs/tags/{tag}"
    subprocess.run(
        ["git", "fetch", "--no-tags", f"https://github.com/{REPOSITORY}.git", ref],
        check=True,
    )
    credential = base64.b64encode(f"{username}:{token}".encode()).decode()
    # Restrict the credential to the GitCode origin and keep it out of command arguments.
    env = dict(os.environ, GIT_CONFIG_COUNT="2", GIT_TERMINAL_PROMPT="0")
    env.update({
        "GIT_CONFIG_KEY_0": "http.https://gitcode.com/.extraHeader",
        "GIT_CONFIG_VALUE_0": f"Authorization: Basic {credential}",
        "GIT_CONFIG_KEY_1": "http.followRedirects",
        "GIT_CONFIG_VALUE_1": "false",
    })
    result = subprocess.run(
        ["git", "-c", "credential.helper=", "push", GITCODE_GIT, f"FETCH_HEAD:{ref}"],
        env=env,
        capture_output=True,
    )
    if result.returncode:
        raise RuntimeError(
            "GitCode rejected the tag push. Check repository write access, token and username, "
            "and whether the tag already points to a different commit."
        )


def verify(stream, asset):
    expected_size = asset["size"]
    digest = hashlib.sha256()
    size = 0
    while chunk := stream.read(1024 * 1024):
        size += len(chunk)
        if size > expected_size:
            break
        digest.update(chunk)
    if size != expected_size or f"sha256:{digest.hexdigest()}" != asset["digest"]:
        raise RuntimeError(f"Size or SHA-256 mismatch for {asset['name']}.")


def verify_mirror(tag, asset):
    name = quote(asset["name"], safe="")
    url = f"{RELEASES_API}/{tag}/attach_files/{name}/download"
    try:
        with request(url) as response:
            verify(response, asset)
    except HTTPError as error:
        raise RuntimeError(f"Public download of {asset['name']} failed (HTTP {error.code}).") from None


def upload(tag, token, asset, file):
    name = asset["name"]
    with file.open("rb") as stream:
        verify(stream, asset)
        stream.seek(0)
        target = gitcode_json(f"/{tag}/upload_url", token, query={"file_name": name})
        url = urlsplit(target["url"])
        if url.scheme != "https" or url.username or url.password:
            raise RuntimeError("GitCode did not return a secure upload URL.")
        headers = {**target["headers"], "Content-Length": str(asset["size"])}
        try:
            with request(target["url"], method="PUT", data=stream, headers=headers):
                pass
        except HTTPError as error:
            raise RuntimeError(f"Upload of {name} failed (HTTP {error.code}).") from None


def mirror(tag, token, username):
    match = re.fullmatch(r"botone-(android|macos|windows)-[0-9]{1,20}", tag)
    if not match:
        raise RuntimeError("Enter a BotONE Android, macOS, or Windows GitHub release tag.")
    release = json.loads(subprocess.check_output(
        ["gh", "api", f"repos/{REPOSITORY}/releases/tags/{tag}"],
    ))
    if release["draft"] or release["prerelease"]:
        raise RuntimeError("Only published, stable GitHub releases can be mirrored.")
    assets = installer_assets(release, match[1])
    push_tag(tag, username, token)

    print(f"Preparing GitCode release {tag}.", flush=True)
    existing = gitcode_json(f"/tags/{tag}", token, missing_ok=True)
    if existing is None:
        existing = gitcode_json("", token, payload={
            "tag_name": tag,
            "name": release["name"] or tag,
            "body": f"{release['body'] or ''}\n\n[GitHub Release]({release['html_url']})",
        })
    mirrored_names = {item["name"] for item in existing["assets"]}
    with tempfile.TemporaryDirectory(prefix="botone-release-") as directory:
        files = Path(directory)
        for asset in assets:
            name = asset["name"]
            if name not in mirrored_names:
                print(f"Downloading {name} from GitHub.", flush=True)
                source = f"https://github.com/{REPOSITORY}/releases/download/{tag}/{quote(name, safe='')}"
                subprocess.run(
                    [
                        "curl", "--fail", "--silent", "--show-error", "--location",
                        "--proto", "=https", "--proto-redir", "=https",
                        "--connect-timeout", "30", "--max-time", "180",
                        "--retry", "2", "--retry-max-time", "360",
                        "--output", str(files / name), source,
                    ],
                    check=True,
                )
                print(f"Uploading {name} to GitCode.", flush=True)
                upload(tag, token, asset, files / name)
            print(f"Verifying the public GitCode download for {name}.", flush=True)
            verify_mirror(tag, asset)
            print(f"Verified GitCode download for {name}.", flush=True)


if __name__ == "__main__":
    try:
        token = os.environ.get("GITCODE_TOKEN")
        username = os.environ.get("GITCODE_USERNAME")
        if not token or not username:
            raise RuntimeError("Configure GITCODE_TOKEN and GITCODE_USERNAME to mirror releases.")
        mirror(sys.argv[1], token, username)
    except (URLError, OSError, subprocess.CalledProcessError, ValueError, KeyError):
        sys.exit("Release mirror failed while reading data or contacting a remote. Retry the same tag.")
    except RuntimeError as error:
        sys.exit(str(error))
