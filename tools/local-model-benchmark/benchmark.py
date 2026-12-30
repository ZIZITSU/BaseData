import base64
import argparse
import csv
import json
import statistics
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument('--model', default='qwen2.5vl:3b')
parser.add_argument('--output', default='results.json')
args = parser.parse_args()
DATA = ROOT / 'dataset'
rows = list(csv.DictReader((DATA / 'demo-complaints.csv').open(encoding='utf-8-sig')))
categories = sorted({row['category'] for row in rows})
schema = {'type': 'object', 'properties': {
    'category': {'type': 'string', 'enum': categories},
    'title': {'type': 'string'}, 'description': {'type': 'string'},
}, 'required': ['category', 'title', 'description']}
results = []
cases = [(row, False) for row in rows]
cases += [(row, True) for row in rows if row['photo']]
for row, photo in cases:
    message = {'role': 'user', 'content': (
        'Draft a campus complaint. Choose exactly one allowed category. '
        'Describe only reported or visible facts. Return JSON. Allowed categories: '
        + json.dumps(categories) + '\nComplaint: '
        + json.dumps({key: row[key] for key in ['title', 'description', 'location']})
    )}
    if photo:
        message['images'] = [base64.b64encode((DATA / row['photo']).read_bytes()).decode()]
    payload = {'model': args.model, 'messages': [message], 'stream': False,
               'format': schema, 'options': {'temperature': 0, 'num_ctx': 4096, 'num_predict': 220},
               'keep_alive': '15m'}
    if args.model.startswith('qwen3.5'):
        payload['think'] = False
    start = time.perf_counter()
    result = {'id': row['demo_id'], 'photo': photo, 'expected': row['category']}
    try:
        request = urllib.request.Request('http://127.0.0.1:11434/api/chat',
            data=json.dumps(payload).encode(), headers={'Content-Type': 'application/json'})
        with urllib.request.urlopen(request, timeout=600) as response:
            body = json.load(response)
        output = json.loads(body['message']['content'])
        result.update(output=output, correct=output.get('category') == row['category'],
                      load_seconds=body.get('load_duration', 0) / 1e9,
                      tokens=body.get('eval_count'),
                      tokens_per_second=body.get('eval_count', 0) / max(body.get('eval_duration', 0) / 1e9, 0.001))
    except Exception as error:
        result.update(error=str(error), correct=False)
    result['seconds'] = round(time.perf_counter() - start, 2)
    results.append(result)
    (ROOT / args.output).write_text(json.dumps(results, indent=2, ensure_ascii=False), encoding='utf-8')
    print(json.dumps(result, ensure_ascii=False), flush=True)
for photo in [False, True]:
    group = [result for result in results if result['photo'] == photo]
    print(json.dumps({'photo': photo, 'cases': len(group),
        'correct': sum(result['correct'] for result in group),
        'median_seconds': statistics.median(result['seconds'] for result in group)}), flush=True)
