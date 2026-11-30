#!/usr/bin/env python3
"""Scores the office mic benchmark: raw mic vs Apple voice isolation.

Reads ~/Library/Logs/Brim/bench/ (takes saved with voiceBenchmark on), runs
each take through Whisper, and compares with the test sentences. Takes are
matched to sentences in order, per mode: 1st raw take = sentence 1, etc.

    python3 support/bench-score.py
"""
import csv, os, re, subprocess, sys, tempfile

ROUNDS = {
    "1": [
        "Tolong cek PR di Jira, terus merge ke main kalau sudah aman. Kirim.",
        "Besok jam sepuluh ada meeting review design di Google Calendar, jangan lupa. Kirim.",
        "Padding button di layout ini terlalu besar, kecilkan jadi delapan. Kirim.",
        "Saya lagi di kantor, agak ramai, nanti saya telepon balik setelah makan siang. Kirim.",
        "Buka Figma, ambil token warna, lalu deploy versi baru ke Touch Bar. Kirim.",
    ],
    "2": [
        "Coba cek kenapa build Brim gagal, terus kasih tahu error-nya. Kirim.",
        "Tolong review PR nomor empat, fokus ke bagian voice isolation. Kirim.",
        "Jadwalkan meeting sama tim design hari Kamis jam dua siang. Kirim.",
        "Ganti warna button jadi abu-abu, terus padding-nya dua belas. Kirim.",
        "Aku mau pulang jam lima, tolong ingatkan beli kopi di jalan. Kirim.",
    ],
}
# BRIM_ROUND=2 scores round 2 sentences (default round 1).
SENTENCES = ROUNDS[os.environ.get("BRIM_ROUND", "1")]
BENCH = os.environ.get("BRIM_BENCH") or os.path.expanduser("~/Library/Logs/Brim/bench")
MODEL = os.path.expanduser("~/Library/Application Support/Brim/ggml-small.bin")
APPS = ["/Applications/Brim.app", os.path.expanduser("~/Applications/Brim.app")]
WHISPER = next((a + "/Contents/Resources/whisper-cli" for a in APPS if os.path.exists(a + "/Contents/Resources/whisper-cli")), None)


# Number words count the same as digits ("delapan" = "8").
NUMBERS = {"nol": "0", "satu": "1", "dua": "2", "tiga": "3", "empat": "4", "lima": "5", "enam": "6",
           "tujuh": "7", "delapan": "8", "sembilan": "9", "sepuluh": "10", "sebelas": "11"}
TEENS = {"dua": "12", "tiga": "13", "empat": "14", "lima": "15", "enam": "16", "tujuh": "17", "delapan": "18", "sembilan": "19"}


def words(text):
    raw = re.findall(r"\w+", text.lower())
    out, i = [], 0
    while i < len(raw):
        if i + 1 < len(raw) and raw[i + 1] == "belas" and raw[i] in TEENS:
            out.append(TEENS[raw[i]]); i += 2; continue
        out.append(NUMBERS.get(raw[i], raw[i])); i += 1
    return out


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
        # Optional "sentence" column (1-5) overrides the order, e.g. after a warm-up take.
        if row.get("sentence"):
            if row["sentence"] == "skip":
                continue
            n = int(row["sentence"]) - 1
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
