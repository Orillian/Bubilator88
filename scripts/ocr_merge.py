"""Fill gaps in a full-screen JSONL pass from a narrow-strip pass."""
import json
import re
import sys


def merge(full, strips):
    result = list(full)
    short = [b for b in strips if 2 <= len(b[5]) <= 5 and b[3] <= 90
             and re.fullmatch(r'[ぁ-んァ-ヶー一-龯]+', b[5])]
    for box in short:
        name, x, y, w, h, text = box
        # Require a stack of left-aligned short labels.
        neighbors = [b for b in short if b[0] == name and abs(x-b[1]) < 5
                     and abs(y-b[2]) <= 65]
        if len(neighbors) < 3:
            continue
        if any(n == name and abs(cy-y) < (ch+h)*0.4 and cx < x+w and cx+cw > x
               for n, cx, cy, cw, ch, _ in result):
            continue
        result.append(box)
    return result


if __name__ == '__main__':
    with open(sys.argv[1]) as full, open(sys.argv[2]) as strips:
        for box in merge(list(map(json.loads, full)), list(map(json.loads, strips))):
            print(json.dumps(box, ensure_ascii=False))
