"""Build the Markdown shared by GitHub Releases and Sparkle."""

import re
import subprocess

from version import TAG, version_parts


REPOSITORY = "https://github.com/iuxt/Cat"


# Match the entire subject so a version followed by a description is kept.
VERSION_ONLY = re.compile(
    r"(?:(?:chore|build)(?:\(release\))?:\s*)?"
    r"(?:(?:release|bump|update)(?: version)?(?: to)?|version|(?:更新|升级|发布)版本(?:至|到)?)?"
    rf":?\s*v?{TAG.removeprefix('v')}",
    re.IGNORECASE,
)


def stable_tags(root):
    """Yield reachable stable releases, newest version first."""
    tags = subprocess.check_output(
        ["git", "tag", "--merged", "HEAD", "--sort=-version:refname", "--list", "v*"],
        cwd=root, encoding="utf-8", errors="replace",
    )
    for name in tags.splitlines():
        try:
            parts = version_parts(name[1:], "tag")
        except ValueError:
            continue  # Prerelease or invalid tag.
        yield name, parts


def release_history(root, tag):
    """Return the preceding stable tag and up to 100 newest non-version subjects."""
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, encoding="utf-8", errors="replace")

    # A retry can already have the release tag.
    current = version_parts(tag[1:], "release tag")
    previous = next((name for name, parts in stable_tags(root) if parts < current), None)

    revision = f"refs/tags/{previous}..HEAD" if previous else "HEAD"
    log = git("log", "--no-merges", "--format=%ct %s", "-z", revision, "--")
    # Git's traversal order can differ from timestamp order across branches.
    entries = [record.split(" ", 1) for record in log.split("\0") if record]
    entries.sort(key=lambda entry: int(entry[0]), reverse=True)
    titles = [title for _, title in entries if title.strip() and not VERSION_ONLY.fullmatch(title.strip())]
    return previous, titles[:100]


def manual_notes(root, version):
    """Read only this release's section, never the rolling Unreleased list."""
    path = root / "CHANGELOG.md"
    if not path.is_file():
        return ""
    text = path.read_text(encoding="utf-8")
    for section in re.split(r"(?m)^##[ \t]+", text)[1:]:
        heading, _, body = section.partition("\n")
        if heading.split(" ", 1)[0] in (version, f"[{version}]"):
            return body.strip()
    return ""


def markdown_subject(title):
    # A subject is literal text, even when it contains a link, HTML or list syntax.
    title = re.sub(r"([\\`*_\[\]~<>&])", r"\\\1", title)
    title = re.sub(r"^([#+-])", r"\\\1", title)
    return re.sub(r"^(\d{1,9})([.)])(?=\s|$)", r"\1\\\2", title)


def release_changelog(root, tag):
    previous, titles = release_history(root, tag)
    history = f"compare/{previous}...{tag}" if previous else f"commits/{tag}"
    sections = [
        manual_notes(root, tag[1:]),
        "## Changelog",
        "\n".join(f"- {markdown_subject(title)}" for title in titles),
        f"[Full commit history]({REPOSITORY}/{history})",
    ]
    return "\n\n".join(section for section in sections if section)
