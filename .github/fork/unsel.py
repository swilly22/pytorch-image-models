# failures in junit.xml that are not in the tests-for selection, as pytest ids (case kept). A selection
# id without a case (test_x) keeps every case of it; one with a case (test_x[a]) keeps that case.
import sys, json, re, os, xml.etree.ElementTree as ET
junit, sel_json = sys.argv[1:]
fails = {(tc.get("classname"), tc.get("name")) for tc in ET.parse(junit).iter("testcase")
         if tc.find("failure") is not None or tc.find("error") is not None}
sel = set()
d = json.load(open(sel_json)) if os.path.exists(sel_json) else {"tests": [], "run_all": True}
for t in d["tests"]:
    path, _, name = t.partition("::"); parts = name.split("::")
    sel.add((path[:-3].replace("/", ".") + ("." + ".".join(parts[:-1]) if len(parts) > 1 else ""), parts[-1]))
def kept(c, n):
    return d.get("run_all") or (c, n) in sel or (c, re.sub(r"\[.*", "", n)) in sel
print(f"#failures={len(fails)}", file=sys.stderr)
for c, n in sorted(x for x in fails if not kept(*x)):
    parts = c.split(".")
    for k in range(len(parts), 0, -1):
        p = "/".join(parts[:k]) + ".py"
        if os.path.exists(p):
            print(p + "::" + "::".join(parts[k:] + [n])); break
    else:
        print(f"UNMAPPED {c}::{n}")
