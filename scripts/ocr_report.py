"""Usage: ocr_report.py before.jsonl after.jsonl reference [reference ...]"""
from collections import Counter
import json
from pathlib import Path
import re
import sys
import unicodedata

from ocr_score import normalize, distance


def load(path):
    return sorted(json.loads(unicodedata.normalize('NFC', row))
                  for row in Path(path).read_text().splitlines())


def report(reference, frames):
    scores = [Counter(), Counter()]
    print('##', Path(reference).name)
    print('\n|画像|Y|正解|作業前|現在|\n|---|---:|---|---|---|')
    for row in Path(reference).read_text().splitlines():
        name, pos, text = unicodedata.normalize('NFC', row).split(maxsplit=2)
        y, *bounds = map(int, pos.split(':'))
        left, right = bounds or (-1, 641)
        target = normalize(text)
        outputs = []
        for count, boxes in zip(scores, frames):
            actual = normalize(''.join(s for n, x, cy, w, h, s in boxes
                                       if name == n and left <= x < right and abs(y-cy) < 8))
            count.update(rows=1, exact=actual == target, chars=len(target),
                         errors=distance(target, actual), missing=not actual,
                         body=re.sub(r'^[0-9A-Z][:.)]?', '', actual) == target)
            outputs.append('✓' if actual == target else actual or '—')
        print('|'+ '|'.join(str(s).replace('|', '\\|') for s in [name, y, text, *outputs]) + '|')
    for label, count in zip(['作業前', '現在'], scores):
        print(f"\n{label}　完全一致 {count['exact']}/{count['rows']}、"
              f"文字誤り {count['errors']}/{count['chars']}、枠なし {count['missing']}。")
        if 'choices' in reference:
            print(f"先頭の英数字1字と直後の区切り記号を除いた一致は {count['body']} 件。")
    print()


if __name__ == '__main__':
    frames = list(map(load, sys.argv[1:3]))
    print('# 翻訳用OCRの比較\n')
    print('作業前と現在の順。✓ は空白除去と NFKC 正規化後の完全一致、— は採点範囲内に認識枠なし。')
    print('同じ行の断片は左から連結。Y は640×400画面の行中心で、許容範囲は上下8ピクセル未満。\n')
    for path in sys.argv[3:]:
        report(path, frames)
