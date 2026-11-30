"""Picks upright photos from the Unsplash Lite dataset and fetches a small copy of each.
The copies are only measured on the build machine; none of them is kept or shipped."""
import concurrent.futures, csv, os, random, sys, urllib.request

tsv, out, count = sys.argv[1], sys.argv[2], int(sys.argv[3])
shard, shards = (int(sys.argv[4]), int(sys.argv[5])) if len(sys.argv) > 5 else (0, 1)
os.makedirs(out, exist_ok=True)
csv.field_size_limit(10 ** 8)
rows = []
with open(tsv, newline='', encoding='utf-8') as f:
    for r in csv.DictReader(f, delimiter='\t', quoting=csv.QUOTE_NONE):
        try:
            shape = float(r['photo_aspect_ratio'])
            downloads = int(float(r.get('stats_downloads') or 0))
        except (TypeError, ValueError):
            continue
        url = r.get('photo_image_url') or ''
        if 0.6 <= shape <= 0.85 and url.startswith('https://'):
            rows.append((downloads, r['photo_id'], url))
rows.sort(reverse=True)
half = min(len(rows), count // 2)
rest = rows[half:]
pick = rows[:half] + random.Random(7).sample(rest, min(count - half, len(rest)))
total = len(pick)
pick = [p for i, p in enumerate(sorted(pick, key=lambda r: r[1])) if i % shards == shard]
print('upright photos in the dataset:', len(rows), 'taking', total, 'this part', len(pick), flush=True)

def get(item):
    _, pid, url = item
    path = os.path.join(out, pid + '.jpg')
    for _ in range(3):
        try:
            req = urllib.request.Request(url + '?w=448&q=72&fm=jpg', headers={'User-Agent': 'plumb-camera reference builder (github.com/austins47-web/plumb-camera)'})
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = resp.read()
            if len(data) > 2000:
                with open(path, 'wb') as o:
                    o.write(data)
                return 1
        except Exception:
            pass
    return 0

with concurrent.futures.ThreadPoolExecutor(12) as ex:
    got = sum(ex.map(get, pick))
print('fetched', got, 'of', len(pick), flush=True)
