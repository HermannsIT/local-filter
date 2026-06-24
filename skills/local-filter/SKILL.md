---
name: local-filter
description: >
  Uses local Qwen3.6-35B-nonThinking for cheap pre-processing before cloud calls.
  Three patterns: pre-filter search results, summarize files, route to module.
  Auto-invoked per CLAUDE.md rules. Disable per-project with LOCAL_FILTER: disabled.
---

# local-filter

Delegate cheap classification/summarization work to the local LLM.
Claude plans and acts; local LLM filters noise.

**Skip this skill entirely** if the project CLAUDE.md contains `LOCAL_FILTER: disabled`.

---

## Pattern 1 — Pre-filter search results

**When:** grep/find/search returns > 5 results and you need to pick the relevant ones.

Write and run this Python script via Bash:

```python
import json, urllib.request, sys

RESULTS = """
<paste numbered list of results here>
"""
QUERY = "<what you are looking for>"

payload = json.dumps({
    "model": "Qwen3.6-35B-A3B-nonThinking",
    "messages": [
        {
            "role": "user",
            "content": f"Query: {QUERY}\n\nResults:\n{RESULTS}\n\nWhich result numbers are most relevant? Reply with comma-separated numbers only, e.g.: 2,5,7"
        }
    ],
    "max_tokens": 32,
    "temperature": 0.0
}).encode()

req = urllib.request.Request(
    "http://127.0.0.1:8080/v1/chat/completions",
    data=payload,
    headers={"Content-Type": "application/json"}
)
try:
    with urllib.request.urlopen(req, timeout=30) as r:
        data = json.load(r)
        print(data["choices"][0]["message"]["content"].strip())
except Exception as e:
    print(f"LOCAL_FILTER_UNAVAILABLE: {e}", file=sys.stderr)
    print("ALL")  # fallback: use all results
```

Parse the returned numbers. Read/process only those results.
If output is `ALL` (fallback), proceed with all results normally.

---

## Pattern 2 — Summarize files before context

**When:** about to read > 3 files to answer a question (not for code changes — use local-coder for those).

For each file, write and run:

```python
import json, urllib.request, sys

FILE_PATH = "<path>"
FILE_CONTENT = """<file content>"""
QUESTION = "<what you need to know>"

payload = json.dumps({
    "model": "Qwen3.6-35B-A3B-nonThinking",
    "messages": [
        {
            "role": "user",
            "content": f"Question: {QUESTION}\n\nFile: {FILE_PATH}\n\n{FILE_CONTENT}\n\nSummarize only the parts relevant to the question. Be concise. Max 10 lines."
        }
    ],
    "max_tokens": 256,
    "temperature": 0.0
}).encode()

req = urllib.request.Request(
    "http://127.0.0.1:8080/v1/chat/completions",
    data=payload,
    headers={"Content-Type": "application/json"}
)
try:
    with urllib.request.urlopen(req, timeout=60) as r:
        data = json.load(r)
        print(data["choices"][0]["message"]["content"].strip())
except Exception as e:
    print(f"LOCAL_FILTER_UNAVAILABLE: {e}", file=sys.stderr)
    print("FULL_READ_NEEDED")  # fallback: read file directly
```

Use the summary as context. Only do a full file read if output is `FULL_READ_NEEDED`.

---

## Pattern 3 — Route to module

**When:** problem description is vague, codebase has 3+ top-level modules/packages, no clear file target.

```python
import json, urllib.request, sys

PROBLEM = "<problem description>"
MODULES = """
<list of modules with one-line descriptions>
e.g.:
- auth/: authentication, JWT, sessions
- api/: REST endpoints, request handling
- db/: database models, migrations
- worker/: background jobs, queues
"""

payload = json.dumps({
    "model": "Qwen3.6-35B-A3B-nonThinking",
    "messages": [
        {
            "role": "user",
            "content": f"Problem: {PROBLEM}\n\nModules:\n{MODULES}\n\nWhich 1-2 module names most likely contain the issue? Reply with module names only, comma-separated."
        }
    ],
    "max_tokens": 32,
    "temperature": 0.0
}).encode()

req = urllib.request.Request(
    "http://127.0.0.1:8080/v1/chat/completions",
    data=payload,
    headers={"Content-Type": "application/json"}
)
try:
    with urllib.request.urlopen(req, timeout=30) as r:
        data = json.load(r)
        print(data["choices"][0]["message"]["content"].strip())
except Exception as e:
    print(f"LOCAL_FILTER_UNAVAILABLE: {e}", file=sys.stderr)
    print("ALL")
```

Search those modules first. Only broaden if nothing found.

---

## Failure behavior

All patterns print to stderr on error and return a safe fallback (`ALL` / `FULL_READ_NEEDED`).
Never block on local LLM unavailability — always proceed with the fallback.
