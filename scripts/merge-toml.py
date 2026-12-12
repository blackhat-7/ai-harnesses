# Usage: merge-toml.py FILE < values.json
# Sets each top-level key of the JSON object in the TOML file FILE and keeps the
# file's other keys, which apps write at runtime (project trust, plugins). For a
# table it sets each entry and keeps the others, so an MCP server another app
# added (the ChatGPT app's computer use) stays.
import json
import os
import sys

import tomlkit

path = sys.argv[1]
try:
    with open(path) as f:
        doc = tomlkit.parse(f.read())
except FileNotFoundError:
    doc = tomlkit.document()
except tomlkit.exceptions.ParseError as error:
    print(f"warning: {path} is not valid TOML ({error}); rewriting it", file=sys.stderr)
    doc = tomlkit.document()

for key, value in json.load(sys.stdin).items():
    if isinstance(value, dict) and isinstance(doc.get(key), dict):
        for name, entry in value.items():
            doc[key][name] = entry
    else:
        doc[key] = value

tmp = f"{path}.new"
with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
    f.write(tomlkit.dumps(doc))
os.replace(tmp, path)
