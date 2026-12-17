"""Choose a stable release tag without writing tags or contacting GitHub."""
import os
import re
import subprocess

STABLE = re.compile(r"v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def parse(tag):
    match = STABLE.fullmatch(tag)
    if not match:
        raise SystemExit("Expected a stable version like 1.2.3 or v1.2.3")
    return tuple(map(int, match.groups()))


def next_version(previous, messages):
    if not previous:
        return 1, 0, 0
    major, minor, patch = previous
    if re.search(r"^(?:\w+(?:\(.+?\))?!:|BREAKING[ -]CHANGE:)", messages, re.M):
        return major + 1, 0, 0
    if re.search(r"^feat(?:\(.+?\))?:", messages, re.M):
        return major, minor + 1, 0
    if re.search(r"^(?:fix|perf|revert)(?:\(.+?\))?:", messages, re.M):
        return major, minor, patch + 1
    raise SystemExit("No releasable commits. Specify next_version to override.")


if __name__ == "__main__":
    if os.environ.get("PUBLISH") == "true" and os.environ["GITHUB_REF"] != "refs/heads/main":
        raise SystemExit("Publish from main only")
    tags = [tag for tag in git("tag").splitlines() if STABLE.fullmatch(tag)]
    last = max(tags, key=parse, default=None)
    requested = os.environ.get("NEXT_VERSION")
    if requested:
        version = parse(requested)
    elif last:
        version = next_version(parse(last), git("log", "--format=%B", f"{last}..HEAD"))
    else:
        version = (1, 0, 0)
    if last and version <= parse(last):
        raise SystemExit(f"Version must be newer than {last}")
    tag = "v" + ".".join(map(str, version))
    print(f"Selected {tag}")
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print(f"tag={tag}", file=output)
