import hashlib
import json
import sys
import tarfile


def config_digest(path, tag):
    with tarfile.open(path, "r:*") as archive:
        manifests = json.load(archive.extractfile("manifest.json"))

        tags = {
            tag,
            "docker.io/library/" + tag,
            "library/" + tag,
        }

        matches = [
            m for m in manifests
            if tags.intersection(m.get("RepoTags") or [])
        ]

        if len(matches) != 1:
            raise ValueError("Expected exactly one manifest for " + tag)

        data = archive.extractfile(matches[0]["Config"]).read()
        config = json.loads(data)

        if (config.get("os"), config.get("architecture")) != ("linux", "amd64"):
            raise ValueError("Expected a linux/amd64 image")

        return "sha256:" + hashlib.sha256(data).hexdigest()


if __name__ == "__main__":
    try:
        print(config_digest(*sys.argv[1:]))
    except Exception as exc:
        sys.exit(f"Image configuration verification failed: {exc}")
