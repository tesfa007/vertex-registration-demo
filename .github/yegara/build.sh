#!/usr/bin/env bash
# Makes the website files for Yegara (cPanel): build.sh <folder of the repository> <new empty folder>
# The same files as on Vercel, without the parts that are only for Vercel, and with .htaccess made from vercel.json.
set -euo pipefail
src=$1; out=$2
mkdir -p "$out"
rsync -a --exclude=/.git --exclude=/.github --exclude=/.gitignore --exclude=/.vercelignore --exclude=/vercel.json --exclude=/api \
  --exclude-from=<(grep -v '^#' "$src/.vercelignore") "$src/" "$out/"
python3 -I - "$src/vercel.json" "$src/.github/yegara/htaccess.txt" "$out/.htaccess" <<'P'
import json, os, sys
rules = json.load(open(sys.argv[1]))['headers']
common = []
for r in rules:
    for h in r['headers']:
        if r['source'] == '/(.*)': common.append(f'  Header always set {h["key"]} "{h["value"]}"')
        else:
            assert h['key'] in ('Cache-Control', 'X-Robots-Tag') and len(r['headers']) == 1 and r['source'].endswith('/(.*)'), 'New kind of rule in vercel.json: ' + r['source']
            # A small .htaccess in that folder. Every server understands it.
            folder = os.path.join(os.path.dirname(sys.argv[3]), r['source'][1:-5])
            open(os.path.join(folder, '.htaccess'), 'w').write(f'<IfModule mod_headers.c>\n  Header always set {h["key"]} "{h["value"]}"\n</IfModule>\n')
t = open(sys.argv[2]).read().replace('@HEADERS@', '\n'.join(common))
open(sys.argv[3], 'w').write(t)
P
for f in index.html staff-portal/member-registration.html mobile-app/index.html .htaccess; do test -s "$out/$f"; done
find "$out" -type d -exec chmod 755 {} +; find "$out" -type f -exec chmod 644 {} +
