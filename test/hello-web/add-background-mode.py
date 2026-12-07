#!/usr/bin/env python3
"""Add the continuous-task fields to the generated HAP module.json.

The OpenHarmony SDK pack does not expose a backgroundModes property, so the HAP
packaging target calls this after restool writes the resolved module.json and
before ohos_packing_tool packs it.
"""
import json
import sys

path = sys.argv[1]
with open(path, encoding='utf-8') as f:
    doc = json.load(f)

module = doc.setdefault('module', {})
abilities = module.get('abilities') or []
for ability in abilities:
    ability['backgroundModes'] = ['dataTransfer']

permissions = module.setdefault('requestPermissions', [])
names = {p.get('name') for p in permissions if isinstance(p, dict)}
if 'ohos.permission.KEEP_BACKGROUND_RUNNING' not in names:
    permissions.append({'name': 'ohos.permission.KEEP_BACKGROUND_RUNNING'})

with open(path, 'w', encoding='utf-8') as f:
    json.dump(doc, f, indent=2, ensure_ascii=False)
    f.write('\n')
print(f'patched {path}: backgroundModes=dataTransfer, KEEP_BACKGROUND_RUNNING')
