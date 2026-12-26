#!/bin/bash
# FORK ONLY: case-level selection checks with a narrow recording (a few models' cases).
set -u
A=$RUNNER_TEMP/av/bin/auryn; O=$RUNNER_TEMP/out; mkdir -p $O
export AURYN_HOME=$RUNNER_TEMP/ah AURYN_AUTO_INSTALL=0 AURYN_EMBED=0
git config user.name fork; git config user.email fork@example.com
K="resnet10t or resnet18 or vit_tiny_patch16_224 or nest_tiny or deit_tiny or hgnetv2_b0 or efficientnet_b0 or test_layers"
mkdir -p .auryn; cat > .auryn/tests.toml <<TOML
[[runner]]
name = "pytest"
kind = "pytest"
root = ""
jobs = 2
env = { PYTEST_ADDOPTS = "--forked -k '$K'" }
TOML
git add -A; git commit -qm narrow; REC=$(git rev-parse HEAD)
$A ingest repo . --deep off --trigger manual > $O/ingest.log 2>&1
$A coverage collect --path . 2>&1 | tee $O/collect.log | tail -3
sel() {  # $1 label: tests-for the commits since REC, plugin + json
  $A tests-for --base $REC --head HEAD --json --pytest-plugin $O/$1.plugin > $O/$1.json 2> $O/$1.err
  python3 -c "import json;d=json.load(open('$O/$1.json'));print('$1', 'run_all=',d['run_all'], 'tests=',len(d['tests']), 'selected_tests=',d.get('selected_tests'), 'known=',d.get('known_tests'))"
  echo "--- $1 auryn_tests.txt:"; cat $O/$1.plugin/auryn_tests.txt 2>/dev/null | head -40
}
runplug() {  # $1 label: run the plugin's selection within the narrow set
  PYTHONPATH=$O/$1.plugin python -m pytest -q -p no:cacheprovider --forked -n 2 -k "$K" -p auryn_select --junitxml=$O/$1.run.xml > $O/$1.run.log 2>&1
  echo "$1 plugin run: $(tail -1 $O/$1.run.log)"
}
insert() {  # $1 file $2 function: a harmless first statement in that function
  python3 - "$1" "$2" <<'PY'
import ast,sys
p,fn=sys.argv[1:]; src=open(p).read().split("\n"); t=ast.parse("\n".join(src))
for n in ast.walk(t):
    if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef)) and n.name==fn:
        b=n.body[0]; src.insert(b.lineno-1," "*b.col_offset+"_case_check = None"); break
else: sys.exit("no "+fn)
open(p,"w").write("\n".join(src))
PY
}
# A: a change only nest models run
insert timm/models/nest.py forward_features; git commit -qam "A: nest only"; sel A; runplug A; git reset -q --hard $REC
# B: a change every model runs
insert timm/models/_builder.py build_model_with_cfg; git commit -qam "B: shared"; sel B; git reset -q --hard $REC
# planted bugs in model PRs: selection of the PR, then a raise in every function it changed, narrow suite
for pr in 2918 2956 2904; do
  git fetch -q origin replay-$pr; git diff 43b549bfe9d680bc94284cfd0b611152d18e97d7 FETCH_HEAD | git apply --index && git commit -qm "pr $pr"
  sel pr$pr
  python3 $RUNNER_TEMP/fork/mutate.py . $REC | tee $O/pr$pr.mutated
  python -m pytest -q -p no:cacheprovider --forked -n 2 -k "$K" --junitxml=$O/pr$pr.mut.xml > $O/pr$pr.mut.log 2>&1
  python3 - $O/pr$pr.mut.xml $O/pr$pr.plugin/auryn_tests.txt $O/pr$pr.json <<'PY'
import sys,json,re,xml.etree.ElementTree as ET
x,t,j=sys.argv[1:]; d=json.load(open(j)); ids=set(open(t).read().split()) if not d["run_all"] else None
fails=[]
for tc in ET.parse(x).iter("testcase"):
    if tc.find("failure") is not None or tc.find("error") is not None:
        c=tc.get("classname"); n=tc.get("name"); fails.append(c.replace(".","/")+".py::"+n)
def kept(f): return ids is None or f in ids or re.sub(r"\[.*\]$","",f) in ids
miss=[f for f in fails if not kept(f)]
print(f"PLANTED {x.split('/')[-1]}: failures={len(fails)} outside selection={len(miss)}", miss[:10])
PY
  git reset -q --hard $REC
done
