"""Score JSONL output against UTF-8 rows: image_stem center_y[:left:right] reference_text."""
import json
import sys
import unicodedata


def normalize(text):
    return ''.join(unicodedata.normalize('NFKC', text).split())


def distance(a, b):
    row = list(range(len(b)+1))
    for i, c in enumerate(a, 1):
        prev, row = row, [i]
        for j, d in enumerate(b, 1):
            row.append(min(prev[j]+1, row[-1]+1, prev[j-1]+(c != d)))
    return row[-1]


def score(reference, path):
    with open(path) as f:
        boxes = sorted(json.loads(line) for line in f)
    errors = missing = total = exact = 0
    for name, center, text in reference:
        position = [int(part) for part in center.split(':')]
        left, right = position[1:] or (-1, 641)
        actual = normalize(''.join(s for n, x, y, w, h, s in boxes
                                   if n == name and left <= x < right and abs(y-position[0]) < 8))
        target = normalize(text)
        errors += distance(target, actual)
        total += len(target)
        missing += not actual
        exact += actual == target
    print(path, errors, '/', total, 'missing', missing, 'exact', exact)


if __name__ == '__main__':
    with open(sys.argv[1]) as f:
        reference = [line.strip().split(maxsplit=2) for line in f if line.strip()]
    for path in sys.argv[2:]:
        score(reference, path)
