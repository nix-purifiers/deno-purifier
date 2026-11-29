# SPDX-License-Identifier: MIT
import functools
import hashlib
import http.server
import json
import subprocess
import sys
import tempfile
import threading
import urllib.request
from pathlib import Path
from xml.etree import ElementTree


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check_jar(archive, prefix, files):
    arguments = [part for name, data in files.items() for part in (prefix + name, sha(data))]
    subprocess.run(
        ["java", "ResourceConsumer.java", str(archive), *arguments], check=True, timeout=30
    )


def check_browser(chromium, root, files, answer):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=root)
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            url = f"http://127.0.0.1:{server.server_port}/"
            for name, data in files.items():
                with urllib.request.urlopen(url + name, timeout=5) as response:
                    assert response.read() == data, name
            with tempfile.TemporaryDirectory(prefix="browser-") as profile:
                result = subprocess.run(
                    [
                        chromium,
                        "--headless",
                        "--no-sandbox",
                        "--disable-gpu",
                        "--disable-dev-shm-usage",
                        "--disable-background-networking",
                        "--no-first-run",
                        f"--user-data-dir={profile}",
                        "--virtual-time-budget=3000",
                        "--dump-dom",
                        url + "browser.html",
                    ],
                    check=True,
                    capture_output=True,
                    text=True,
                    timeout=45,
                )
                assert f'<p id="answer">{answer}</p>' in result.stdout, result.stdout
        finally:
            server.shutdown()
            thread.join()


spec = json.loads(Path(sys.argv[1]).read_text())
receipts = []
for target in spec["targets"]:
    producer, root = (Path(target[key]) for key in ("producer", "documentRoot"))
    files = {name: (producer / name).read_bytes() for name in ("main.js", "browser.html")}
    for name, data in files.items():
        assert (root / name).read_bytes() == data, name
    check_jar(target["resourceJar"], "", files)
    version = target["version"]
    module, = json.loads(Path(target["mavenCatalog"]).read_text())["modules"]
    assert module["originalVersion"] == version
    published = module["version"]
    assert published.startswith(version + "-nix-")
    coordinate = Path(target["maven"]) / "org/webjars/deno/fixture-greeting" / published
    artifact = coordinate / f"fixture-greeting-{published}"
    group, name, pom_version = (
        ElementTree.parse(artifact.with_name(artifact.name + ".pom"))
        .getroot()
        .findtext(f"{{*}}{key}")
        for key in ("groupId", "artifactId", "version")
    )
    assert (group, name, pom_version) == ("org.webjars.deno", "fixture-greeting", published)
    prefix = f"META-INF/resources/webjars/fixture-greeting/{version}/"
    check_jar(artifact.with_name(artifact.name + ".jar"), prefix, files)
    if spec["chromium"]:
        check_browser(spec["chromium"], root, files, target["answer"])
    receipts.append({"mavenVersion": published, **{name: sha(data) for name, data in files.items()}})

assert receipts[0]["main.js"] != receipts[1]["main.js"]
assert receipts[0]["mavenVersion"] != receipts[1]["mavenVersion"]
Path(sys.argv[2]).write_text(json.dumps(receipts) + "\n")
