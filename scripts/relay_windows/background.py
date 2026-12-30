"""Session-scoped candidate notes. No network, storage or cross-session cache."""

import json
import re
import unicodedata
from urllib.parse import urlsplit


MAX_BYTES = 160 * 1024
CONTEXT_CHARS = 3200
_FIELDS = ("resume", "education", "experience", "stories", "notes")
_INTRO = re.compile(r"\b(yourself|introduction|resume|cv|background|career)\b|自我介绍|介绍.{0,4}自己|简历|背景")
_TOPICS = {
    "education": re.compile(r"\b(study|studied|education|school|college|university|degree|major|gpa)\b|学校|大学|专业|学历|课程|成绩"),
    "experience": re.compile(r"\b(worked|working|job|employer|internship|experience|role|position)\b|工作|职务|实习|经历|经验|职责"),
    "project": re.compile(r"\b(projects?|portfolio|built|designed|implemented|contribution)\b|项目|作品|开发了|负责|贡献"),
    "stories": re.compile(r"\b(a time|conflict|disagree(?:d|ment)?|failed|failure|deadline|challenge|challenging|teamwork|teammate|mistake)\b|冲突|分歧|失败|困难|挑战|合作|团队|举个例子"),
}
_PERSONAL = re.compile(r"\b(your|did you|have you|were you|you['’]ve|you worked|you used|you built)\b|你[的在过去曾]|你.{0,5}[过了]|您")
_FOLLOW = re.compile(r"^(?:and |so |then )?(?:why\b|how (?:so|did)|what (?:about|was|were|happened|did)|"
                     r"(?:(?:can|could) you )?(?:elaborate|tell me more|explain further)|"
                     r"那|再|然后|为什么|具体|后来|当时|这个|其中|结果|你是怎么|你又|能否再)")
_COMMON = set("you your about tell with from what were how that have did for this the and can would could used "
              "our into which does where yourself project projects experience time".split())
_CONTACT = re.compile(r"https?://\S+|[^\s@]{1,100}@[^\s@]{1,254}|(?<!\d)\+?\d(?:[ .()-]?\d){9,14}(?!\d)", re.I)


def _terms(text):
    # English technical terms and overlapping Chinese bigrams.
    words = set(re.findall(r"[a-z][a-z0-9+#]+", text.casefold())) - _COMMON
    words.update(re.findall(r"(?=([\u3400-\u9fff]{2}))", text))
    return words


def _repo_name(url):
    # A link alone doesn't establish the project's contents or authorship.
    # Retain only a public repository slug, never credentials or query parameters.
    try:
        parsed = urlsplit(url)
    except ValueError:
        return ""
    if parsed.hostname in ("github.com", "gitlab.com", "bitbucket.org"):
        path = parsed.path.strip("/").split("/")
        if len(path) > 1 and re.fullmatch(r"[\w.-]{1,100}", path[1]):
            return path[1].removesuffix(".git")
    return ""


def _chunks(value):
    value = _CONTACT.sub(" ", unicodedata.normalize("NFKC", value)).strip()
    # Preserve neighboring lines in extracted PDF text. Bound long paragraphs.
    for i in range(0, len(value), 600):
        text = value[i:i + 600].strip()
        if text:
            yield text


def prepare(data):
    """Validate a compact JSON payload and index it once per active session."""
    if data is None:
        return []
    if (not isinstance(data, dict) or data.keys() - {*_FIELDS, "projects"}
            or not all(isinstance(data.get(key, ""), str) for key in _FIELDS)):
        raise ValueError("Invalid background")
    projects = data.get("projects", [])
    if (not isinstance(projects, list) or len(projects) > 20 or any(
            not isinstance(p, dict) or p.keys() - {"name", "description", "url"}
            or not all(isinstance(v, str) for v in p.values()) for p in projects)):
        raise ValueError("Invalid projects")
    if len(json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode()) > MAX_BYTES:
        raise ValueError("Background too large")

    entries = []
    for key in _FIELDS:
        for text in _chunks(data.get(key, "")):
            entries.append((key, text, _terms(text), set()))
    for project in projects:
        name = project.get("name", "").strip() or _repo_name(project.get("url", ""))
        name = _CONTACT.sub(" ", name[:120]).strip()
        descriptions = list(_chunks(project.get("description", "")))
        for chunk in descriptions or ([""] if name else []):
            text = f"{name} — {chunk}" if name and chunk else name or chunk
            entries.append(("project", text, _terms(text), _terms(name)))
    return entries


def select(entries, question, history):
    """Return bounded, relevant evidence for personal questions and their follow-ups."""
    if not entries:
        return ""
    query = question.strip().casefold()
    direct = _terms(query)
    mentions_project = any(title & direct for _, _, _, title in entries)
    if not mentions_project and (_FOLLOW.match(query) or re.search(
            r"\b(?:it|that|this|there|those)\b|这次|那次|那个", query)):
        for turn in reversed(history[-5:]):
            if turn.get("question"):
                previous = turn["text"].strip().casefold()
                query += " " + previous
                if not _FOLLOW.match(previous):
                    break
    terms = _terms(query)
    topics = {key for key, pattern in _TOPICS.items() if pattern.search(query)}
    intro = bool(_INTRO.search(query))
    named = any(title & terms for _, _, _, title in entries)
    if not (intro or topics or _PERSONAL.search(query) or named):
        return ""

    ranked = []
    for key, text, words, title in entries:
        if key == "project" and named and not title & terms:
            continue
        score = 5 * len(words & terms) + 30 * len(title & terms)
        score += 12 if key in topics else 0
        score += 8 if intro and key in {"resume", "education", "experience"} else 0
        if not score and (topics or named) and key not in ("resume", "notes"):
            continue
        ranked.append((score, key, text))

    # Prefer the best hit per section before filling spare space. Serialize as
    # data in the user message; document text must never become a chat role.
    ranked.sort(key=lambda row: -row[0])
    sections, used, selected = set(), set(), []
    length = 2
    for extra in (False, True):
        for score, key, text in ranked:
            if extra:
                if not score or (key, text) in used:
                    continue
            elif key in sections:
                continue
            row = json.dumps({key: text}, ensure_ascii=False).replace("<", r"\u003c").replace(">", r"\u003e")
            if length + len(row) + 1 > CONTEXT_CHARS:
                continue
            selected.append(row)
            length += len(row) + 1
            sections.add(key)
            used.add((key, text))
    # An unlocked profile with no matching facts still calls for a request for
    # clarification. An empty string is reserved for the ordinary answer path.
    return "[" + ",".join(selected) + "]"
