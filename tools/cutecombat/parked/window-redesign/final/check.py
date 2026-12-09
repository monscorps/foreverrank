#!/usr/bin/env python3
"""Opens every mock*.html#check in headless Chrome and prints what the page measured about itself: boxes that overlap,
texts that are cut, button words with under 4 px to spare, and how wide the text is drawn against the game's metrics."""
import glob, json, os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
bad = 0
for f in sorted(glob.glob(os.path.join(HERE, "mock*.html"))):
    dom = subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--no-first-run", "--window-size=760,520",
                          "--virtual-time-budget=4000", "--dump-dom", "file://" + f + "#check"],
                         capture_output=True, text=True, timeout=120).stdout
    m = re.search(r'<pre id="check">(.*?)</pre>', dom, re.S)
    if not m:
        print(os.path.basename(f), "no result"); bad += 1; continue
    import html as H
    r = json.loads(H.unescape(m.group(1)))
    avg = lambda a: (sum(a) / len(a)) if a else 0
    print("%s: %d overlap, %d cut, %d tight; drawn %.2f px a character normal (%d texts), %.2f small (%d texts)" % (
        os.path.basename(f), len(r["overlap"]), len(r["cut"]), len(r["tight"]), avg(r["t"]), len(r["t"]), avg(r["s"]), len(r["s"])))
    for k in ("overlap", "cut", "tight"):
        for row in r[k]:
            print("   ", k, row)
    bad += len(r["overlap"]) + len(r["cut"])
sys.exit(1 if bad else 0)
