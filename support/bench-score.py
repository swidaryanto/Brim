#!/usr/bin/env python3
"""Scores the office mic benchmark: raw mic vs Apple voice isolation.

Reads ~/Library/Logs/Brim/bench/ (takes saved with voiceBenchmark on), runs
each take through Whisper, and compares with the test sentences. Takes are
matched to sentences in order, per mode: 1st raw take = sentence 1, etc.

    python3 support/bench-score.py
"""
import csv, os, re, subprocess, sys, tempfile

SENTENCES = [
    "Tolong cek PR di Jira, terus merge ke main kalau sudah aman. Kirim.",
    "Besok jam sepuluh ada meeting review design di Google Calendar, jangan lupa. Kirim.",
    "Padding button di layout ini terlalu besar, kecilkan jadi delapan. Kirim.",
    "Saya lagi di kantor, agak ramai, nanti saya telepon balik setelah makan siang. Kirim.",
    "Buka Figma, ambil token warna, lalu deploy versi baru ke Touch Bar. Kirim.",
]
BENCH = os.environ.get("BRIM_BENCH") or os.path.expanduser("~/Library/Logs/Brim/bench")
MODEL = os.path.expanduser("~/Library/Application Support/Brim/ggml-small.bin")
APPS = ["/Applications/Brim.app", os.path.expanduser("~/Applications/Brim.app")]
WHISPER = next((a + "/Contents/Resources/whisper-cli" for a in APPS if os.path.exists(a + "/Contents/Resources/whisper-cli")), None)


def words(text):
    return re.findall(r"\w+", text.lower())


def accuracy(ref, hyp):
    """Word accuracy = 1 - word error rate (edit distance over words)."""
    r, h = words(ref), words(hyp)
    d = list(range(len(h) + 1))
    for i in range(1, len(r) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(h) + 1):
            cur = min(d[j] + 1, d[j - 1] + 1, prev + (r[i - 1] != h[j - 1]))
            prev, d[j] = d[j], cur
    return max(0.0, 1 - d[len(h)] / max(1, len(r)))


def whisper(caf):
    if not WHISPER or not os.path.exists(MODEL):
        return ""
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "take.wav")
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", caf, wav], check=True, capture_output=True)
        out = subprocess.run([WHISPER, "-m", MODEL, "-l", "id", "-nt", "-np", "-t", "4", "-f", wav],
                             capture_output=True, text=True).stdout
        return " ".join(out.split())


def main():
    path = os.path.join(BENCH, "bench.csv")
    if not os.path.exists(path):
        sys.exit("No takes yet: " + path)
    rows = list(csv.DictReader(open(path)))
    seen, results = {}, {}
    print(f"{'take':<20} {'#':>2} {'brim':>6} {'whisper':>8} {'kirim':>6}  heard")
    for row in rows:
        mode = row["mode"]
        n = seen.get(mode, 0); seen[mode] = n + 1
        ref = SENTENCES[n % len(SENTENCES)]
        caf = os.path.join(BENCH, row["file"])
        wtext = whisper(caf) if os.path.exists(caf) else ""
        a_brim, a_whisper = accuracy(ref, row["heard"]), accuracy(ref, wtext)
        kirim = row["kirim"] == "true"
        results.setdefault(mode, []).append((a_brim, a_whisper, kirim))
        print(f"{row['file']:<20} {n % 5 + 1:>2} {a_brim:>6.0%} {a_whisper:>8.0%} {('yes' if kirim else 'NO'):>6}  {row['heard']}")
    print()
    for mode, items in results.items():
        k = len(items)
        print(f"{mode:<10} takes={k}  brim={sum(i[0] for i in items)/k:.0%}  "
              f"whisper={sum(i[1] for i in items)/k:.0%}  kirim={sum(i[2] for i in items)}/{k}")


if __name__ == "__main__":
    main()
